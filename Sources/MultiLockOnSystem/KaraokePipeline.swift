import Foundation
import MultiLockOnSystemKit

// MARK: - 19d-3b The settings of the Karaoke Pipeline

/// The 2nd pipeline, beside the one of `EngineManager`. The two don't know each other, so a pipeline preset never changes how songs are
/// timed.
@MainActor
@Observable
final class KaraokePipelineSettings {
    static let key = "engines.karaokePipeline"

    private(set) var configuration: KaraokePipelineConfiguration {
        didSet { defaults?.set(try? JSONEncoder().encode(configuration), forKey: Self.key) }
    }

    /// Nil keeps tests, snapshots and the self-test away from the choices of the user.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        configuration = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(KaraokePipelineConfiguration.self, from: $0) } ?? .init()
    }

    func update(_ name: String, undoManager: UndoManager? = nil, _ change: (inout KaraokePipelineConfiguration) -> Void) {
        var new = configuration
        change(&new)
        install(new, name, undoManager)
    }

    private func install(_ new: KaraokePipelineConfiguration, _ name: String, _ undoManager: UndoManager?) {
        let old = configuration
        guard new != old else { return }
        configuration = new
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] in $0.install(old, name, undoManager) }
        undoManager?.setActionName(name)
    }
}

// MARK: - The voice alone

/// Looks up the voice that a worker took out of the sound of an episode.
nonisolated enum DryVocalStem {
    /// The file of the pipeline, or the one that Stage 1.5 made for speech recognition. A stem of another choice of the pipeline is
    /// none of both.
    static func url(in folder: URL, pipelineFile: String?) -> URL? {
        if let pipelineFile {
            let url = folder.appending(path: pipelineFile)
            if AudioTrackExtractor.isValidWaveFile(at: url) { return url }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // `audio_vocal_mlx_audio.wav`. The filter without a model only makes the instruments quieter, so it comes last.
        return files.filter { $0.pathExtension == "wav" && $0.lastPathComponent.contains("_vocal_") }
            .sorted { (isFilter($0) ? 1 : 0, $0.lastPathComponent) < (isFilter($1) ? 1 : 0, $1.lastPathComponent) }
            .first(where: AudioTrackExtractor.isValidWaveFile)
    }

    private static func isFilter(_ url: URL) -> Bool { url.lastPathComponent.hasSuffix("_vocal_spectral.wav") }
}

extension AppModel {
    var karaokePipeline: KaraokePipelineConfiguration { subReviewTools.pipeline.configuration }

    /// The voice of an episode, while **Dry Vocals in Waveform and Spectrogram** is on and there is one. Nil shows the sound as it is.
    func dryVocalStem(of jobUID: UUID) async -> URL? { karaokePipeline.showsDryStem ? await vocalStem(of: jobUID) : nil }

    /// The voice of an episode when a worker took it out of the sound.
    func vocalStem(of jobUID: UUID) async -> URL? {
        let file = karaokePipeline.dryStemFileName, folder = stageCache.stage15VocalIsolatedDirectory(for: jobUID, create: false)
        return await BackgroundIO.run { DryVocalStem.url(in: folder, pipelineFile: file) }
    }

    /// The sound that the strips of a line show.
    func shownSound(of jobUID: UUID) async -> AudioPCMSource {
        let sound = await episodeSound(of: jobUID)
        // The stems are made from the WAV of Stage 1.5, which only has the first track.
        guard sound.audioTrackIndex == 0, let stem = await dryVocalStem(of: jobUID) else { return sound }
        return AudioPCMSource(cachedWavURL: stem, videoURL: sound.videoURL, audioTrackIndex: 0, ffmpegPath: sound.ffmpegPath)
    }
}
