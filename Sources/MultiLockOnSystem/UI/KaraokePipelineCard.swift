import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-3b Settings > Engines & Pipeline > Karaoke Pipeline

/// The steps between the sound of a song and timed syllables, in the order that they run. **Auto-Time Syllables** uses them in Sub
/// Review and on the Karaoke page.
struct KaraokePipelineCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let pipeline = model.karaokePipeline
        Section {
            voice(pipeline)
            syllables(pipeline)
            Toggle("Dry Vocals in Waveform and Spectrogram", isOn: setting(\.showsDryStem, "Dry Vocals in Strips"))
                .help("Show the voice alone in Sub Review once the episode has a file of it. Without one, the strips show the whole sound")
            look(pipeline)
        } header: {
            HStack(spacing: Space.sm) {
                Text("Karaoke Pipeline")
                InfoPopoverButton(
                    title: "Karaoke Pipeline",
                    message: "How Auto-Time Syllables listens to a song. It is apart from the stages above, so a pipeline preset never changes it.\n\nStart with the raw mix: MMS 300M Karaoke was trained on whole songs. If a line is timed badly, take the voice out first, and take off its echo if there is a lot of it. Every step runs on this Mac."
                )
            }
        } footer: {
            Text("For Auto-Time Syllables in Sub Review and Karaoke. Everything runs on this Mac.")
        }
        .id("engines-karaoke")
    }

    // MARK: The steps

    @ViewBuilder
    private func voice(_ pipeline: KaraokePipelineConfiguration) -> some View {
        AdaptiveOptionPicker(
            "Vocal Isolation", options: KaraokeVocalIsolationModel.allCases, selection: setting(\.vocalIsolation, "Vocal Isolation"),
            help: pipeline.vocalIsolation.repository ?? "The aligner hears the whole song"
        ) { $0.title }
        note(pipeline.vocalIsolation.detail)

        Toggle("Vocal De-Reverb", isOn: Binding(
            get: { pipeline.activeDereverb != nil },
            set: { isOn in update("Vocal De-Reverb") { $0.dereverb = isOn ? .bsRoformer : nil } }
        ))
        .disabled(!pipeline.isolatesVocals)
        .help(pipeline.isolatesVocals
            ? "Take the echo off the isolated voice with \(KaraokeDereverbModel.bsRoformer.rawValue)" : "Turn on Vocal Isolation first")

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
    private func syllables(_ pipeline: KaraokePipelineConfiguration) -> some View {
        Toggle("Split Romaji into Morae", isOn: setting(\.splitsMorae, "Split Romaji into Morae"))
            .help("kimi becomes ki and mi, and tōkyō becomes tō and kyō. Off keeps each word in one piece. Kana is always divided")

        AdaptiveOptionPicker(
            "Syllable Aligner", options: KaraokeAlignerModel.allCases, selection: setting(\.aligner, "Syllable Aligner"),
            help: pipeline.aligner.rawValue
        ) { $0.title }
        note(pipeline.aligner == .mmsKaraokeJapanese
            ? "For Japanese songs, with the raw mix first. Songs in other languages go to Qwen3 ForcedAligner."
            : "For songs in many languages, in their own scripts.")

        Toggle("Compare Raw Mix and Dry Vocals", isOn: Binding(
            get: { pipeline.activelyComparesRawAndDry }, set: { isOn in update("Compare Raw Mix and Dry Vocals") { $0.comparesRawAndDry = isOn } }
        ))
        .disabled(!pipeline.isolatesVocals)
        .help(pipeline.isolatesVocals ? "Align each line with both sounds and keep the surer one. Takes twice as long" : "Turn on Vocal Isolation first")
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
