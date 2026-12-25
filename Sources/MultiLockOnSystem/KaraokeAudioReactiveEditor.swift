import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19k Effects that follow the sound

/// Which effects get stronger on loud syllables or on the beat, and by how much. Each change is one `⌘Z` step.
struct KaraokeAudioReactiveEditor: View {
    static let title = "Follow the Sound"
    static let help = "Effects that are stronger on loud syllables and weaker on quiet ones"
    /// For the search.
    static var options: [KaraokeEffectBrowser.Option] {
        [.init(title, help), .init("Audio-Reactive", "Voice loudness and beats")]
            + KaraokeAudioReactiveConfig.Driver.allCases.map { .init($0.title, $0.help) } + KaraokeAudioReactiveConfig.Target.allCases.map { .init($0.title, $0.help) }
    }

    @Environment(AppModel.self) private var model
    let steps: KaraokeChoiceSteps

    var body: some View {
        let animation = steps.now.animation, usable = animation.reactiveTargets
        Toggle("Effects Follow the Voice or the Beat", isOn: steps.binding({ $0.animation.audioReactive != nil }, { $0.animation.audioReactive = $1 ? KaraokeAudioReactiveConfig() : nil }))
            .toggleStyle(.checkbox)
            .help(Self.help + ". The exported .ass keeps the result and needs no audio")
        if let config = animation.audioReactive {
            AdaptiveOptionPicker(
                "Listen To", options: KaraokeAudioReactiveConfig.Driver.allCases, selection: binding(\.driver), help: "What makes an effect stronger"
            ) { $0.title }
            .fixedSize()
            KaraokeSlotNote(config.driver.help + ".")
            WrappingRow(spacing: Space.md) {
                ForEach(KaraokeAudioReactiveConfig.Target.allCases, id: \.self) { target in
                    Toggle(target.title, isOn: steps.binding({ $0.animation.audioReactive?.targets.contains(target) == true }, { choice, isOn in
                        if isOn { choice.animation.audioReactive?.targets.insert(target) } else { choice.animation.audioReactive?.targets.remove(target) }
                    }))
                    .toggleStyle(.checkbox)
                    .disabled(!usable.contains(target))
                    .help(usable.contains(target) ? target.help : "This animation has nothing of that yet. " + target.hint)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                slider("Sensitivity", config.sensitivity, KaraokeAudioReactiveConfig.sensitivityRange, "How far loud and quiet syllables are apart. At 0% every syllable is the same", \.sensitivity)
                slider("Floor", config.floor, KaraokeAudioReactiveConfig.floorRange, "The strength that a quiet syllable keeps", \.floor)
                slider("Ceiling", config.ceiling, KaraokeAudioReactiveConfig.ceilingRange, "The strength that a loud syllable never passes", \.ceiling)
            }
            .font(.caption)
            .controlSize(.small)
            KaraokeSlotNote(note(config, usable))
        }
    }

    private func slider(
        _ name: String, _ value: Double, _ range: ClosedRange<Double>, _ help: String, _ path: WritableKeyPath<KaraokeAudioReactiveConfig, Double>
    ) -> some View {
        KaraokeSliderRow(name: name, title: Self.title, value: value, range: range, help: help, format: .percent, steps: steps) {
            steps.choice.wrappedValue.animation.audioReactive?[keyPath: path] = $0
        }
    }

    private func binding<Value: Hashable>(_ path: WritableKeyPath<KaraokeAudioReactiveConfig, Value>) -> Binding<Value> {
        steps.binding({ ($0.animation.audioReactive ?? .init())[keyPath: path] }, { $0.animation.audioReactive?[keyPath: path] = $1 })
    }

    private func note(_ config: KaraokeAudioReactiveConfig, _ usable: Set<KaraokeAudioReactiveConfig.Target>) -> String {
        if usable.isDisjoint(with: config.targets) { return "Nothing here follows the sound yet. Choose a glow, a jump, particles or a backdrop, and switch it on above." }
        return hasSound ? "Each syllable follows the sound of its song. Dry vocals give the best result."
            : "No sound is read for these lines yet, so they follow an example curve: long syllables are loud, and every other one has a beat."
    }

    /// Of the lines of the sheet in Sub Review, or of the song on the Karaoke page.
    private var hasSound: Bool {
        guard let request = model.subReviewTools.animations.editing else { return model.karaokeDocument?.sound != nil }
        return model.karaokeSound.songs[request.jobUID]?.isEmpty == false
    }
}

extension KaraokeAudioReactiveConfig.Driver {
    var title: String {
        switch self {
        case .loudness: "Voice Loudness"
        case .beat: "Beat Accents"
        case .both: "Voice or Beat"
        }
    }

    var help: String {
        switch self {
        case .loudness: "A syllable that is sung louder than the rest of the song has stronger effects"
        case .beat: "A syllable that starts on a strong hit of the music has stronger effects"
        case .both: "Whichever is stronger counts"
        }
    }
}

extension KaraokeAudioReactiveConfig.Target {
    var title: String {
        switch self {
        case .glow: "Glow"
        case .pop: "Jump & Scale"
        case .particles: "Particles"
        case .backdrop: "Backdrop"
        }
    }

    var help: String {
        switch self {
        case .glow: "How wide and bright a glow is"
        case .pop: "How far a syllable grows or jumps"
        case .particles: "How many shapes there are, and how large"
        case .backdrop: "How large and clear the shape behind a syllable is"
        }
    }

    /// Where the effect is that it needs.
    var hint: String {
        switch self {
        case .glow: "Choose a glow under Fill or Beat"
        case .pop: "Choose a jump or Pop & Return under Beat"
        case .particles: "Switch on Particles"
        case .backdrop: "Switch on Backdrop"
        }
    }
}
