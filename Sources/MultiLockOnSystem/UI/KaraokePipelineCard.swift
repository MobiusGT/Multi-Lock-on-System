import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-3b / 20n-QA4 Settings > Engines & Pipeline > Karaoke Pipeline

/// The steps between the sound of a song and timed syllables, in the order that they run. **Auto-Time Syllables** uses them in Sub
/// Review and on the Karaoke page.
struct KaraokePipelineCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let pipeline = model.karaokePipeline
        let readiness = pipeline.readiness(
            statuses: model.modelCache.statuses,
            downloadingModelID: model.modelCache.downloadingModelID,
            hasWorkerVenv: model.workerSync.hasVirtualEnvironment,
            installedExtras: model.workerSync.installedExtras,
            hasFFmpeg: model.dependencies.probes[.ffmpeg]?.isInstalled == true
        )

        Section {
            if !readiness.isReady {
                missingRequirementsBanner(readiness)
            }
            voice(pipeline, readiness: readiness)
            syllables(pipeline, readiness: readiness)
            Toggle("Dry Vocals in Waveform and Spectrogram", isOn: setting(\.showsDryStem, "Dry Vocals in Strips"))
                .help("Show the voice alone in Sub Review once the episode has a file of it. Without one, the strips show the whole sound")
            look(pipeline)
        } header: {
            HStack(spacing: Space.sm) {
                Text("Karaoke Pipeline")
                InfoPopoverButton(
                    title: "Karaoke Pipeline",
                    message: "How Auto-Time Syllables listens to a song. It is apart from the stages above, so a pipeline preset never changes it.\n\n\(KaraokeVocalIsolationModel.rawMix.detail) If a line is timed badly, take the voice out first, and take off its echo if there is a lot of it. Every step runs on this Mac."
                )
                Spacer()
                if readiness.isReady {
                    StatusBadge(title: "Ready", symbol: "checkmark.circle.fill", tone: .ready)
                } else {
                    StatusBadge(
                        title: "\(readiness.missingItems.count) Missing",
                        symbol: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                }
            }
        } footer: {
            Text("For Auto-Time Syllables in Sub Review and Karaoke. Everything runs on this Mac.")
        }
        .id("engines-karaoke")
    }

    // MARK: Missing-Model Warning Banner

    @ViewBuilder
    private func missingRequirementsBanner(_ readiness: KaraokePipelineReadiness) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Surface.warning)
                    .accessibilityHidden(true)
                Text(readiness.summaryHeadline)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: Space.sm)
                Button("Open Karaoke Models") {
                    let target = readiness.missingItems.first?.scrollTarget ?? LocalModelRole.karaokeAndVocalAudio.sectionID
                    model.showDependencies(at: target)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Jump straight to Settings → Dependencies → Karaoke Models")
            }

            ForEach(readiness.missingItems) { item in
                HStack(alignment: .top, spacing: Space.sm) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("\(item.stepTitle): \(item.name)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(item.impact)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Space.sm)
                    if item.stepTitle == KaraokeModelStep.forcedAlignment.title,
                       !readiness.availableAlternativeAligners.isEmpty {
                        ForEach(readiness.availableAlternativeAligners) { alt in
                            Button("Use \(alt.title)") {
                                update("Syllable Aligner") { $0.aligner = alt }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Switch Syllable Aligner to \(alt.title), which is already installed on this Mac")
                        }
                    }
                    if let repoID = item.repoID, let spec = model.modelCache.spec(forRepoID: repoID) {
                        let isDownloading = model.modelCache.downloadingModelID == spec.id
                        Button(isDownloading ? "Downloading…" : "Download") {
                            Task {
                                await model.modelCache.download(
                                    spec: spec,
                                    dependencies: model.dependencies,
                                    workerSync: model.workerSync
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isDownloading || model.dependencies.isBusy)
                        .help("Download \(spec.displayName) (\(spec.approximateDownloadSize)) into the local model cache")
                    } else {
                        Button("Open Dependencies") {
                            model.showDependencies(at: item.scrollTarget)
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                        .help("Install \(item.name) in Settings → Dependencies")
                    }
                }
            }
        }
        .padding(Space.md)
        .background(Surface.warningFill, in: shape)
        .overlay(shape.strokeBorder(Surface.warning.opacity(0.4), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(readiness.summaryHeadline)
    }

    // MARK: The steps

    @ViewBuilder
    private func voice(_ pipeline: KaraokePipelineConfiguration, readiness: KaraokePipelineReadiness) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Vocal Isolation", options: KaraokeVocalIsolationModel.allCases, selection: setting(\.vocalIsolation, "Vocal Isolation"),
                help: pipeline.vocalIsolation.repository ?? "The aligner hears the whole song"
            ) { $0.title }
            stepBadge(readiness.vocalIsolation, target: KaraokeModelStep.vocalSeparation.sectionID)
        }
        note(pipeline.vocalIsolation.detail)

        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Toggle("Vocal De-Reverb", isOn: Binding(
                get: { pipeline.activeDereverb != nil },
                set: { isOn in update("Vocal De-Reverb") { $0.dereverb = isOn ? .bsRoformer : nil } }
            ))
            .disabled(!pipeline.isolatesVocals)
            .help(pipeline.isolatesVocals
                ? "Take the echo off the isolated voice with \(KaraokeDereverbModel.bsRoformer.rawValue)" : "Turn on Vocal Isolation first")
            Spacer(minLength: Space.sm)
            stepBadge(readiness.dereverb, target: KaraokeModelStep.dereverb.sectionID)
        }

        let shootoutJob = model.selectedJobUID.flatMap { model.fetchJob(uid: $0) } ?? model.firstJob()
        HStack(spacing: Space.sm) {
            Button("30s Vocal Separation Shootout…", systemImage: "waveform.badge.magnifyingglass") {
                model.openVocalShootout(jobUID: shootoutJob?.uid)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(shootoutJob == nil)
            .help(shootoutJob == nil
                ? "Add an episode in Capture & Queue to benchmark vocal separators"
                : "Benchmark native Core ML SubRoformer and MLX vocal separators on a 30-second clip with instant A/B audition")
            Spacer()
        }
    }

    @ViewBuilder
    private func syllables(_ pipeline: KaraokePipelineConfiguration, readiness: KaraokePipelineReadiness) -> some View {
        Toggle("Split Romaji into Morae", isOn: setting(\.splitsMorae, "Split Romaji into Morae"))
            .help("kimi becomes ki and mi, and tōkyō becomes tō and kyō. Off keeps each word in one piece. Kana is always divided")

        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Syllable Aligner", options: KaraokeAlignerModel.allCases, selection: setting(\.aligner, "Syllable Aligner"),
                help: pipeline.aligner.rawValue
            ) { $0.title }
            stepBadge(readiness.aligner, target: KaraokeModelStep.forcedAlignment.sectionID)
        }
        if pipeline.aligner == .qwen3 {
            note("Made for speech. MMS 300M Karaoke is much more accurate for singing in Japanese.")
            Button("Switch to MMS 300M Karaoke") {
                model.switchKaraokeAligner(to: .mmsKaraokeJapanese, undoManager: undoManager)
            }
        } else {
            note("For Japanese songs, with the raw mix first. Songs in other languages go to Qwen3 ForcedAligner.")
        }

        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Toggle("Refine Timing with Kugiri (Stage B)", isOn: Binding(
                get: { pipeline.usesKugiri },
                set: { isOn in update("Refine Timing with Kugiri") { $0.refineWithKugiri = isOn } }
            ))
            .disabled(pipeline.aligner == .qwen3)
            .help(pipeline.aligner == .qwen3
                ? "Choose MMS 300M Karaoke to use Kugiri. Qwen3 does not provide MMS features."
                : "Refine MMS-300M syllable starts and held endings on the raw mix with a ~20 MB MLX model.")
            Spacer(minLength: Space.sm)
            stepBadge(readiness.timingRefiner, target: KaraokeModelStep.timingRefinement.sectionID)
        }

        Toggle("Compare Raw Mix and Dry Vocals", isOn: Binding(
            get: { pipeline.activelyComparesRawAndDry }, set: { isOn in update("Compare Raw Mix and Dry Vocals") { $0.comparesRawAndDry = isOn } }
        ))
        .disabled(!pipeline.isolatesVocals)
        .help(pipeline.isolatesVocals ? "Align each line with both sounds and keep the surer one. Takes twice as long" : "Turn on Vocal Isolation first")

        Toggle("Retry Weak Lines on Isolated Vocals", isOn: Binding(
            get: { pipeline.activelyRetriesWeakLines },
            set: { isOn in update("Retry Weak Lines on Isolated Vocals") { $0.retryWeakLinesOnVocals = isOn } }
        ))
        // Without a separator it can still be turned off.
        .disabled(pipeline.isolatesVocals || (readiness.retrySeparator == nil && !pipeline.retryWeakLinesOnVocals))
        .help(weakLinesHelp(pipeline, separator: readiness.retrySeparator))

        Toggle("Detect Held Note Endings", isOn: setting(\.detectHeldNotes, "Detect Held Note Endings"))
            .help("Listen for the end of the last note in each line, up to 1.2 seconds later. It never runs past the cue or into the next line")
    }

    private func weakLinesHelp(_ pipeline: KaraokePipelineConfiguration, separator: KaraokeVocalIsolationModel?) -> String {
        if pipeline.isolatesVocals { return "Vocal Isolation is on, so every line is already aligned on the isolated voice" }
        guard let separator else {
            return "Download a vocal separator in Settings → Dependencies → Karaoke Models first. SubRoformer can’t do this"
        }
        return "Try only the weak lines again on vocals from \(separator.title), and keep the better result. Not for pasted lyrics without cues"
    }

    @ViewBuilder
    private func stepBadge(_ status: KaraokePipelineStepStatus, target: String) -> some View {
        switch status {
        case .notUsed:
            EmptyView()
        case .ready(let title):
            StatusBadge(title: title, symbol: "checkmark.circle.fill", tone: .ready)
        case .incomplete(let title):
            Button {
                model.showDependencies(at: target)
            } label: {
                StatusBadge(title: title, symbol: "exclamationmark.triangle.fill", tone: .warning)
            }
            .buttonStyle(.plain)
            .help("Finish downloading this model in Settings → Dependencies → Karaoke Models")
        case .missing(let title):
            Button {
                model.showDependencies(at: target)
            } label: {
                StatusBadge(title: title, symbol: "arrow.down.circle", tone: .error)
            }
            .buttonStyle(.plain)
            .help("Download this missing model in Settings → Dependencies → Karaoke Models")
        }
    }

    @ViewBuilder
    private func look(_ pipeline: KaraokePipelineConfiguration) -> some View {
        AdaptiveOptionPicker(
            "Default Effect", options: KaraokeDefaultEffect.allCases, selection: setting(\.defaultEffect, "Default Karaoke Effect"),
            help: "What lines get when they are timed for the first time. Lines that have karaoke already keep their look"
        ) { $0.title }
        note("Forced alignment applies this style to new song lines. Choose None to style them later in Karaoke Studio.")
        switch pipeline.defaultEffect {
        case .none:
            EmptyView()
        case .animation:
            let shelf = model.subReviewTools.animations, isKnown = shelf.preset(named: pipeline.animationName) != nil
            // 19g: a list this long needs the titles of the library.
            Picker("Combination", selection: setting(\.animationName, "Default Combination")) {
                if !isKnown { Text(pipeline.animationName).tag(pipeline.animationName) }
                names("Custom", shelf.saved)
                ForEach(KaraokePresetCategory.allCases, id: \.self) { names($0.title, shelf.open($0.presets)) }
                names("More Combinations", shelf.open(KaraokeAnimationPreset.combos))
                names("Single Effects", shelf.singles)
            }
            .help("The combination that newly timed lines get")
        case .template:
            AdaptiveOptionPicker(
                "Template", options: KaraokeTemplatePreset.allCases, selection: setting(\.template, "Default Template"),
                help: "Karaoke Animation opens with this template"
            ) { $0.title }
            note("A template belongs to a whole song, so it is made with Make Song Block in Karaoke Animation, never by itself.")
        }
    }

    @ViewBuilder
    private func names(_ title: String, _ presets: [KaraokeAnimationPreset]) -> some View {
        if !presets.isEmpty { Section(title) { ForEach(presets) { Text($0.name).tag($0.name) } } }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Changes

    private func update(_ name: String, _ change: (inout KaraokePipelineConfiguration) -> Void) {
        model.subReviewTools.pipeline.update(name, undoManager: undoManager, change)
    }

    private func setting<Value>(_ path: WritableKeyPath<KaraokePipelineConfiguration, Value>, _ name: String) -> Binding<Value> {
        Binding(get: { model.karaokePipeline[keyPath: path] }, set: { value in update(name) { $0[keyPath: path] = value } })
    }
}

extension KaraokeDefaultEffect {
    var title: String {
        switch self {
        case .none: "None"
        case .animation: "Animation Library"
        case .template: "Template (Lua and \\p)"
        }
    }
}
