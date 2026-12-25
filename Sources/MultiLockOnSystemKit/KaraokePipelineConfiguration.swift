import Foundation

// MARK: - 19d-3b The Karaoke Pipeline

/// A model that takes the voice out of a song. All of them run on this Mac.
public enum KaraokeVocalIsolationModel: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The sound as it is.
    case rawMix = "off"
    case kimVocal2 = "mlx-community/mel-roformer-kim-vocal-2-mlx"
    case leadAndBacking = "mobiusNT/karaoke-bs-roformer-mlx"
    case leadAndBackingBecruily = "mobiusNT/bs-roformer-karaoke-mlx"
    case idolAndDuet = "mobiusNT/bs-roformer-viperx-ep317-mlx-fp32"
    case fourStems = "archimickey/SubRoformer"

    public var id: String { rawValue }
    /// Nil for the raw mix.
    public var repository: String? { self == .rawMix ? nil : rawValue }

    public var title: String {
        switch self {
        case .rawMix: "Off / Raw Mix"
        case .kimVocal2: "Mel-RoFormer Kim Vocal 2"
        case .leadAndBacking: "BS-RoFormer Karaoke (anvuew)"
        case .leadAndBackingBecruily: "BS-RoFormer Karaoke (becruily)"
        case .idolAndDuet: "BS-RoFormer ViperX ep317"
        case .fourStems: "SubRoformer"
        }
    }

    /// What it is good for.
    public var detail: String {
        switch self {
        case .rawMix: "The aligner hears the whole song. MMS 300M Karaoke was trained on raw mixes, so start with this one."
        case .kimVocal2: "All voices together, without the instruments. MIT license."
        case .leadAndBacking: "The lead voice apart from the backing vocals."
        case .leadAndBackingBecruily: "The lead voice apart from the backing vocals, with another training set."
        case .idolAndDuet: "For idol groups and duets, where several people sing the lead."
        case .fourStems: "Splits a 48 kHz mix into 4 stems and keeps the voice."
        }
    }
}

/// Takes the echo off an isolated voice.
public enum KaraokeDereverbModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case bsRoformer = "mobiusNT/dereverb-bs-roformer-mlx"

    public var id: String { rawValue }
    public var title: String { "BS-RoFormer De-Reverb" }
}

/// How a line looks once its syllables are timed.
public enum KaraokeDefaultEffect: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, animation, template

    public var id: String { rawValue }
}

/// The steps between the sound of a song and timed syllables. Every one of them can be left out. A new install works as before there
/// was a pipeline: the raw mix goes to the aligner that fits the language.
public struct KaraokePipelineConfiguration: Codable, Equatable, Sendable {
    public var vocalIsolation = KaraokeVocalIsolationModel.rawMix
    /// Nil leaves the echo in.
    public var dereverb: KaraokeDereverbModel?
    /// Off keeps each word of Romaji in one piece.
    public var splitsMorae = true
    public var aligner = KaraokeAlignerModel.mmsKaraokeJapanese
    /// Aligns both sounds and keeps the better one for each line.
    public var comparesRawAndDry = false
    /// The waveform and the spectrogram show the voice alone, once there is a file of it.
    public var showsDryStem = false
    public var defaultEffect = KaraokeDefaultEffect.none
    /// The name of the combination that newly timed lines get.
    public var animationName = "Classic Sweep"
    public var template = KaraokeTemplatePreset.sparkleTrail

    public init() {}

    /// A value of a newer version falls back to its default, so the other settings still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), new = Self()
        func value<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? fallback }
        vocalIsolation = value(.vocalIsolation, new.vocalIsolation)
        dereverb = try? c.decodeIfPresent(KaraokeDereverbModel.self, forKey: .dereverb)
        splitsMorae = value(.splitsMorae, new.splitsMorae)
        aligner = value(.aligner, new.aligner)
        comparesRawAndDry = value(.comparesRawAndDry, new.comparesRawAndDry)
        showsDryStem = value(.showsDryStem, new.showsDryStem)
        defaultEffect = value(.defaultEffect, new.defaultEffect)
        animationName = value(.animationName, new.animationName)
        template = value(.template, new.template)
    }

    // MARK: What runs

    public var isolatesVocals: Bool { vocalIsolation != .rawMix }
    /// Only a voice without instruments can lose its echo. The choice stays for the next time that isolation is on.
    public var activeDereverb: KaraokeDereverbModel? { isolatesVocals ? dereverb : nil }
    public var activelyComparesRawAndDry: Bool { isolatesVocals && comparesRawAndDry }

    /// MMS 300M Karaoke only knows Japanese, so a song in another language always goes to Qwen3.
    public func aligner(for text: String, language: String?) -> KaraokeAlignerModel {
        aligner == .qwen3 ? .qwen3 : .recommended(for: text, language: language)
    }

    /// The file of a finished voice in the `vocal_isolated` folder of an episode. Each combination of models has its own, so another
    /// choice never shows the sound of an old one. Nil for the raw mix.
    public var dryStemFileName: String? {
        guard let repository = vocalIsolation.repository else { return nil }
        return ([repository] + (activeDereverb.map { [$0.rawValue] } ?? [])).map { $0.split(separator: "/").last.map(String.init) ?? $0 }
            .joined(separator: "+") + ".wav"
    }

    /// Tells the worker about the steps that are on. The raw mix without any of them stays the request of 19d with its mora setting.
    public func apply(to payload: inout WorkerAlignKaraokeSyllablesPayload, vocalCacheDirectory: URL?) {
        payload.vocalIsolationModel = vocalIsolation.repository
        payload.dereverbModel = activeDereverb?.rawValue
        payload.splitMorae = splitsMorae
        payload.compareRawAndDry = activelyComparesRawAndDry ? true : nil
        payload.vocalCacheDir = isolatesVocals ? vocalCacheDirectory?.path : nil
    }
}
