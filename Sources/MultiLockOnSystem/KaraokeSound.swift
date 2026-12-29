import Foundation
import MultiLockOnSystemKit

// MARK: - 19k What karaoke hears

/// The sound of songs for the strips of the Karaoke page and for animations that follow it. What was read stays here, so the same song is
/// listened to once.
@MainActor
@Observable
final class KaraokeSoundShelf {
    static let key = "karaoke.timingStrip"

    /// What the strip of a line shows. These are views, so ⌘Z leaves them alone.
    struct Choices: Codable, Equatable {
        var showsSpectrogram = true
        var showsBeats = false
        var showsPitch = false
        /// Whether a tapped syllable goes to a beat close to it.
        var snapsToBeats = false
    }

    enum Jump: Equatable {
        /// Of the page, by its index.
        case line(Int)
        /// Of a song: the first of the lines that are sung at the same time.
        case group(UUID)
        case song(UUID)
        case animations

        var section: KaraokeSection {
            switch self {
            case .line: .lines
            case .group, .song, .animations: .style
            }
        }
    }

    var choices: Choices { didSet { if choices != oldValue { defaults?.set(try? JSONEncoder().encode(choices), forKey: Self.key) } } }
    /// The line whose strip has the keys, when there are two of them on the page. Nil for whichever is there.
    var keyLine: AnyHashable?
    /// A line that the page should scroll to, because its strip only has keys while it shows.
    var jump: Jump?
    /// The songs of an episode, in times of its video.
    fileprivate(set) var songs: [UUID: [KaraokeSoundEnvelope]] = [:]

    /// Hosted previews use sample audio. Tests with a WAV fixture opt into reading it on their own shelf.
    @ObservationIgnored var usesSampleAudio = Store.isOverridden
    @ObservationIgnored let analyzer = KaraokeAudioAnalyzer()
    @ObservationIgnored let windows = AudioWaveformWindowCache(capacity: 12)
    /// Which files `songs` was read from.
    @ObservationIgnored fileprivate var origins: [UUID: String] = [:]
    /// Changes of lines that wait for their sound, in the order in which someone asked for them.
    @ObservationIgnored fileprivate var waiting: Task<Void, Never>?
    @ObservationIgnored fileprivate var waitingCount = 0
    @ObservationIgnored fileprivate var page: (request: PageRequest, task: Task<Void, Never>?)?
    /// Nil keeps tests, snapshots and the self-test away from the choices of the user.
    @ObservationIgnored private let defaults: UserDefaults?

    fileprivate struct PageRequest: Equatable {
        let video: URL?
        let episode: UUID
        let revision: Int
        let isDry: Bool
        let includePitch: Bool
        let span: ClosedRange<Int>
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        choices = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) } ?? Choices()
    }

    /// For tests.
    func finish() async {
        await waiting?.value
        await page?.task?.value
    }
}

/// Where the voice and the music of an episode are.
nonisolated struct KaraokeSoundSources: Sendable {
    /// Only the voice when somebody separated it.
    let voice: AudioPCMSource
    let music: AudioPCMSource
    /// Tests and snapshots have no files.
    var isSynthetic = false

    var hasStem: Bool { voice != music }
    var identity: String { isSynthetic ? "synthetic" : "\(voice.identity)+\(music.identity)" }

    static let synthetic: Self = {
        let none = AudioPCMSource(cachedWavURL: nil, videoURL: nil, audioTrackIndex: 0, ffmpegPath: nil)
        return Self(voice: none, music: none, isSynthetic: true)
    }()

    func reader(_ source: AudioPCMSource) -> KaraokeAudioAnalyzer.Reader {
        guard !isSynthetic else { return { AudioWaveformDetailWindow.syntheticPreview(startMs: $0, endMs: $1, sampleRate: KaraokeAudioAnalysis.sampleRate).samples } }
        return { try await source.samples(startMs: $0, endMs: $1, sampleRate: KaraokeAudioAnalysis.sampleRate) }
    }
}

extension AppModel {
    var karaokeSound: KaraokeSoundShelf { subReviewTools.sound }

    /// The voice alone for its loudness and its notes, also while the strips show the whole sound. Nil without any sound.
    func karaokeSoundSources(of episode: UUID) async -> KaraokeSoundSources? {
        guard !karaokeSound.usesSampleAudio else { return .synthetic }
        let isLoose = episode == KaraokeSongShelf.looseEpisode, mix = isLoose ? karaokePCMSource : await episodeSound(of: episode)
        guard mix.prefersCachedWAV || mix.videoURL != nil && mix.ffmpegPath != nil else { return nil }
        // The stems are made from the first track.
        guard !isLoose, mix.audioTrackIndex == 0, let stem = await vocalStem(of: episode) else { return KaraokeSoundSources(voice: mix, music: mix) }
        return KaraokeSoundSources(voice: AudioPCMSource(cachedWavURL: stem, videoURL: mix.videoURL, audioTrackIndex: 0, ffmpegPath: mix.ffmpegPath), music: mix)
    }

    /// How loud a part of an episode is and where its hits are. Nil without a sound.
    func karaokeEnvelope(of episode: UUID, fromMs start: Int, toMs end: Int, includePitch: Bool = false) async -> KaraokeSoundEnvelope? {
        guard let sources = await karaokeSoundSources(of: episode) else { return nil }
        let span = Self.karaokeSoundSpan(start, end)
        return try? await karaokeSound.analyzer.envelope(
            ofVoice: sources.identity, music: sources.hasStem ? sources.music.identity : nil, revision: cacheRevision, fromMs: span.lowerBound, toMs: span.upperBound,
            includePitch: includePitch, readVoice: sources.reader(sources.voice), readMusic: sources.hasStem ? sources.reader(sources.music) : nil
        )
    }

    /// In whole steps of ten seconds, so a line that moves a little needs no other one.
    nonisolated static func karaokeSoundSpan(_ start: Int, _ end: Int) -> ClosedRange<Int> {
        let step = 10_000, first = max(0, (start - 1_000) / step * step)
        return first...max(first + step, ((end + 1_000) / step + 1) * step)
    }

    // MARK: Lines of Sub Review

    /// Listens to the songs that the lines are in, unless that happened already.
    func readKaraokeSound(for lines: Set<UUID>, includePitch: Bool = false) async {
        let cues = lines.compactMap { fetchCue(uid: $0) }.sorted { $0.startMs < $1.startMs }, shelf = karaokeSound
        guard let episode = cues.first?.jobUID, let sources = await karaokeSoundSources(of: episode) else { return }
        let origin = "\(sources.identity)@\(cacheRevision)"
        if shelf.origins[episode] != origin { (shelf.origins[episode], shelf.songs[episode]) = (origin, nil) }
        for cue in cues where knownKaraokeSound(of: cue, includePitch: includePitch) == nil {
            guard !Task.isCancelled else { return }
            // The whole song, so a line is as loud on its own as among the others.
            let song = sungLines(around: cue.uid).compactMap { fetchCue(uid: $0) }
            var start = min(cue.startMs, song.map(\.startMs).min() ?? cue.startMs), end = max(cue.endMs, song.map(\.endMs).max() ?? cue.endMs)
            if end - start > KaraokeAudioAnalysis.maxSpanMs - 30_000 { (start, end) = (cue.startMs - 60_000, cue.endMs + 60_000) }
            guard let found = await karaokeEnvelope(of: episode, fromMs: start, toMs: end, includePitch: includePitch) else { return }
            shelf.songs[episode, default: []].append(found)
        }
    }

    /// The sound of one line, from its start. Nil until its song was read.
    func knownKaraokeSound(of cue: SubtitleCue) -> KaraokeSoundEnvelope? {
        knownKaraokeSound(of: cue, includePitch: false)
    }

    func knownKaraokeSound(of cue: SubtitleCue, includePitch: Bool) -> KaraokeSoundEnvelope? {
        karaokeSound.songs[cue.jobUID]?.first {
            ($0.notes != nil) == includePitch && $0.startMs <= cue.startMs && cue.endMs <= $0.endMs
        }?.line(fromMs: cue.startMs, toMs: cue.endMs)
    }

    /// Does something with lines once their sound is there. Without a sound to wait for, that is at once.
    func withKaraokeSound(of lines: Set<UUID>, isNeeded: Bool, includePitch: Bool = false, _ change: @escaping @MainActor () -> Void) {
        let shelf = karaokeSound, before = shelf.waiting
        guard isNeeded || before != nil else { return change() }
        shelf.waitingCount += 1
        shelf.waiting = Task { [weak self, count = shelf.waitingCount] in
            await before?.value
            if isNeeded { await self?.readKaraokeSound(for: lines, includePitch: includePitch) }
            guard let self else { return }
            change()
            if karaokeSound.waitingCount == count { karaokeSound.waiting = nil }
        }
    }

    // MARK: The Karaoke page

    /// Listens to the song of the page when its animation follows the sound. The lines keep what was found, so an export needs no audio.
    func refreshKaraokeSound() {
        guard let document = karaokeDocument, karaokeRenderConfig.animation.needsSound, let start = document.lines.map(\.startMs).min(),
              let end = document.lines.map(\.endMs).max(), karaokeVideoURL != nil || Store.isOverridden
        else { return }
        let shelf = karaokeSound, episode = karaokeSongEpisode
        let request = KaraokeSoundShelf.PageRequest(
            video: karaokeVideoURL, episode: episode, revision: cacheRevision, isDry: karaokePipeline.showsDryStem,
            includePitch: karaokeRenderConfig.animation.needsPitch, span: Self.karaokeSoundSpan(start, end)
        )
        if let page = shelf.page, page.request == request, page.task != nil || document.sound != nil { return }
        shelf.page?.task?.cancel()
        shelf.page = (request, Task { [weak self] in
            let found = await self?.karaokeEnvelope(of: episode, fromMs: start, toMs: end, includePitch: request.includePitch)
            guard !Task.isCancelled, let self, shelf.page?.request == request else { return }
            shelf.page?.task = nil
            if let found, karaokeDocument != nil, karaokeDocument?.sound != found { karaokeDocument?.sound = found }
        })
    }

    // MARK: Songs

    /// The sound of a song whose vocalists have effects that follow it.
    func karaokeSound(for song: ImportedKaraokeBlock, of episode: UUID) async -> KaraokeSoundEnvelope? {
        guard song.cast?.profiles.contains(where: { $0.style.animation.needsSound }) == true else { return nil }
        let pitch = song.cast?.profiles.contains { $0.style.animation.needsPitch } == true
        return await karaokeEnvelope(of: episode, fromMs: song.startMs, toMs: song.endMs, includePitch: pitch)
    }
}

// MARK: - 19k The beats of a song

extension AppModel {
    /// Looks for the beats between two times. Nil when there are none to hear.
    func findKaraokeBeats(of episode: UUID, fromMs start: Int, toMs end: Int) async throws -> KaraokeBeatGrid? {
        guard let sources = await karaokeSoundSources(of: episode) else { throw AudioWaveformExtractionError.missingMedia }
        return try await karaokeSound.analyzer.beatGrid(
            of: sources.isSynthetic ? sources.identity : sources.music.identity, revision: cacheRevision, fromMs: max(0, start), toMs: max(start + 1_000, end),
            read: sources.reader(sources.music)
        )
    }

    func karaokePitch(of episode: UUID, fromMs start: Int, toMs end: Int) async throws -> KaraokePitchContour {
        guard let sources = await karaokeSoundSources(of: episode) else { throw AudioWaveformExtractionError.missingMedia }
        return try await karaokeSound.analyzer.pitch(
            of: sources.isSynthetic ? sources.identity : sources.voice.identity, revision: cacheRevision, fromMs: start, toMs: end, read: sources.reader(sources.voice)
        )
    }

    /// The beats of the song on the page, in one `⌘Z` step.
    func setKaraokeBeats(_ grid: KaraokeBeatGrid?, name: String, undoManager: UndoManager?) {
        let old = karaokeBeatGrid, video = karaokeVideoURL, track = karaokeCues.trackList.selection
        guard grid != old else { return }
        karaokeBeatGrid = grid
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            // The song of another video has beats of its own.
            guard model.karaokeVideoURL == video, model.karaokeCues.trackList.selection == track else { return }
            model.setKaraokeBeats(old, name: name, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
    }

    @discardableResult
    func setSongBeats(_ grid: KaraokeBeatGrid?, for song: UUID, of episode: UUID, name: String, undoManager: UndoManager?) -> Bool {
        changeKaraokeSong(song, of: episode, name: name, undoManager: undoManager) { $0.beatGrid = grid }
    }
}
