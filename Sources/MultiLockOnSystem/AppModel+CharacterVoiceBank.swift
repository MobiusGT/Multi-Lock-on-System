import AVFoundation
import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Observation
import PsychoFrame
import SwiftData

// MARK: - Representative Voice Clip Audition via PsychoFrame v0.4.0 extractPCM

/// Lightweight, cancellable representative-clip audition service backed by `PsychoFrameTools.extractPCM`.
/// Extracts only the speaker's bounded representative span (mono `float32`, aligned to container
/// `AudioWaveformPeaks.startTime` / `probe.startTime`) off `@MainActor`, plays via `AVAudioPlayer`,
/// and tears down cleanly on sheet dismiss or app termination.
@MainActor
@Observable
final class VoiceClipAuditionService: NSObject, AVAudioPlayerDelegate, AudioTransport {
    @ObservationIgnored weak var audioOwnership: PlaybackAudioOwnership?
    @ObservationIgnored var audioOutputEnabled = true

    func relinquishAudio() -> Task<Void, Never>? {
        stop()
        return nil
    }

    var activeClipKey: String? = nil
    var isLoading: Bool = false
    var isPlaying: Bool = false
    var lastError: String? = nil

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var extractionTask: Task<Void, Never>?
    @ObservationIgnored private var generation: UInt64 = 0

    func stop() {
        generation &+= 1
        extractionTask?.cancel()
        extractionTask = nil
        player?.stop()
        player = nil
        isLoading = false
        isPlaying = false
        activeClipKey = nil
    }

    func togglePlay(
        clipKey: String,
        source: MediaSource,
        audioTrackOrdinal: Int,
        clip: RepresentativeVoiceClip,
        peaksStartSeconds: Double? = nil
    ) {
        if activeClipKey == clipKey && (isLoading || isPlaying) {
            stop()
            return
        }

        stop()
        lastError = nil
        activeClipKey = clipKey
        isLoading = true
        let token = generation
        let handoff = audioOwnership?.claim(self)

        extractionTask = Task { [weak self] in
            do {
                let wavData = try await Self.extractClipWAVData(
                    source: source,
                    audioTrackOrdinal: audioTrackOrdinal,
                    clip: clip,
                    peaksStartSeconds: peaksStartSeconds
                )
                guard let self, !Task.isCancelled, self.generation == token else { return }
                await handoff?.value
                guard !Task.isCancelled, self.generation == token else { return }
                self.playWAVData(wavData, clipKey: clipKey, token: token)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.generation == token else { return }
                self.stop()
                self.lastError = "Couldn’t audition clip: \(error.localizedDescription)"
            }
        }
    }

    private func playWAVData(_ data: Data, clipKey: String, token: UInt64) {
        guard generation == token else { return }
        do {
            let newPlayer = try AVAudioPlayer(data: data)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            if audioOutputEnabled { _ = newPlayer.play() }
            player = newPlayer
            activeClipKey = clipKey
            isLoading = false
            isPlaying = true
        } catch {
            stop()
            lastError = "Couldn’t play extracted audio clip: \(error.localizedDescription)"
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let current = self.player, ObjectIdentifier(current) == finishedID {
                self.player = nil
                self.isPlaying = false
                self.isLoading = false
                self.activeClipKey = nil
            }
        }
    }

    /// Resolves a `MediaSourceDescriptor` to a playable `PsychoFrame.MediaSource` when the media
    /// exists locally; returns `nil` cleanly for offline/missing files so audition controls disable gracefully.
    nonisolated static func mediaSource(from descriptor: MediaSourceDescriptor) -> MediaSource? {
        let fm = FileManager.default
        switch descriptor.kind {
        case .file(let path):
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else { return nil }
            return .file(URL(fileURLWithPath: trimmed))
        case .dvdTitle(let videoTSPath, let titleIndex):
            let trimmed = videoTSPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else { return nil }
            return .dvdTitle(folderURL: URL(fileURLWithPath: trimmed), titleIndex: max(1, titleIndex), angle: 1)
        case .bdmvPlaylist(let rootPath, let playlistID, let angle, _):
            let trimmed = rootPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else { return nil }
            return .bdmvPlaylist(folderURL: URL(fileURLWithPath: trimmed), playlistID: playlistID, angle: max(1, angle))
        }
    }

    /// Converts container `RationalTime` (e.g. `AudioWaveformPeaks.startTime` or `probe.startTime`) to seconds.
    nonisolated static func seconds(from time: RationalTime?) -> Double? {
        guard let time else { return nil }
        let value = time.cmTime.seconds
        return value.isFinite ? value : nil
    }

    /// Extracts a bounded mono `float32` audio slice off `@MainActor` via `PsychoFrameTools.extractPCM`,
    /// aligned to `AudioWaveformPeaks.startTime` / `probe.startTime`, and packages it as in-memory PCM16 WAV.
    @concurrent
    static func extractClipWAVData(
        source: MediaSource,
        audioTrackOrdinal: Int,
        clip: RepresentativeVoiceClip,
        peaksStartSeconds: Double? = nil
    ) async throws -> Data {
        try Task.checkCancellation()
        let probe = try await PsychoFrameTools.probe(source)
        try Task.checkCancellation()

        let streamIndex: Int? = {
            guard !probe.audioTracks.isEmpty else { return nil }
            if probe.audioTracks.indices.contains(audioTrackOrdinal) {
                return probe.audioTracks[audioTrackOrdinal].streamIndex
            }
            return probe.audioTracks.first?.streamIndex
        }()

        // Align 0-based normalized clip timestamps against container presentation origin
        // (`AudioWaveformPeaks.startTime` when cached, otherwise `probe.startTime`).
        let originSeconds: Double = {
            if let peaks = peaksStartSeconds, peaks.isFinite {
                return peaks
            }
            if let probeOrigin = seconds(from: probe.startTime), probeOrigin.isFinite {
                return probeOrigin
            }
            return 0.0
        }()

        let clampedDurationMs = min(max(350, clip.durationMs), 8_000)
        let startSeconds = originSeconds + (Double(max(0, clip.startMs)) / 1_000.0)
        let endSeconds = startSeconds + (Double(clampedDurationMs) / 1_000.0)

        let request = try PCMExtractionRequest(
            source: source,
            audioTrackIndex: streamIndex,
            timeRangeSeconds: startSeconds...endSeconds,
            targetSampleRate: 48_000,
            channelLayout: .mono,
            sampleFormat: .float32
        )
        let buffer = try await PsychoFrameTools.extractPCM(request)
        try Task.checkCancellation()

        let monoFloats: [Float]
        switch buffer.samples {
        case .float32(let floats):
            monoFloats = floats
        case .int16(let ints):
            monoFloats = ints.map { Float($0) / 32768.0 }
        }
        guard !monoFloats.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return encodeMonoFloat32AsPCM16WAV(samples: monoFloats, sampleRate: buffer.sampleRate)
    }

    /// Packages mono `float32` samples into a standalone little-endian PCM16 RIFF/WAVE payload.
    nonisolated static func encodeMonoFloat32AsPCM16WAV(samples: [Float], sampleRate: Int) -> Data {
        let rate = UInt32(max(8_000, sampleRate))
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = rate * UInt32(blockAlign)
        let dataBytes = UInt32(samples.count * Int(blockAlign))
        let riffSize = UInt32(36) + dataBytes

        var data = Data(capacity: 44 + Int(dataBytes))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, riffSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1)) // PCM
        appendLE(&data, channels)
        appendLE(&data, rate)
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataBytes)

        for sample in samples {
            let clamped = sample.isFinite ? min(1.0, max(-1.0, sample)) : 0.0
            let scaled = (clamped * 32767.0).rounded()
            let pcm = Int16(max(-32768.0, min(32767.0, scaled)))
            appendLE(&data, pcm)
        }
        return data
    }

    private nonisolated static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - Episode Speaker Binding Payload

/// One speaker-to-character confirmation row submitted from `EpisodeSpeakerAssignmentSheet`.
struct EpisodeSpeakerBindingDecision: Equatable, Sendable {
    var speakerID: String
    /// Existing character ID to bind to, or `nil` when creating a new character or skipping.
    var targetCharacterID: UUID?
    /// Non-empty when creating a new character on apply.
    var newCharacterName: String?
    /// Existing voice profile to average into, or `nil` to create a new profile.
    var targetProfileID: UUID?
    var newProfileLabel: String
    /// Must be `true` alongside `isUserConfirmed == true` before any WavLM centroid is enrolled.
    var enrollVoiceProfile: Bool
    /// Explicit user confirmation gate (hard anti-contamination invariant).
    var isUserConfirmed: Bool
    var embedding: [Float]?
    var representativeClip: RepresentativeVoiceClip?

    init(
        speakerID: String,
        targetCharacterID: UUID? = nil,
        newCharacterName: String? = nil,
        targetProfileID: UUID? = nil,
        newProfileLabel: String = "Primary VA",
        enrollVoiceProfile: Bool = false,
        isUserConfirmed: Bool = true,
        embedding: [Float]? = nil,
        representativeClip: RepresentativeVoiceClip? = nil
    ) {
        self.speakerID = speakerID
        self.targetCharacterID = targetCharacterID
        self.newCharacterName = newCharacterName
        self.targetProfileID = targetProfileID
        self.newProfileLabel = newProfileLabel
        self.enrollVoiceProfile = enrollVoiceProfile
        self.isUserConfirmed = isUserConfirmed
        self.embedding = embedding
        self.representativeClip = representativeClip
    }
}

// MARK: - AppModel Character Sheet, Face Thumbnails, Audition & Speaker Binding

extension AppModel {
    /// Updates a Show Preset's unified `ShowCharacterSheet` as one clean `⌘Z` undo step.
    /// Deliberately does NOT invalidate any Stage 1–3.5 caches (`ShowPresetFingerprint.stagesInvalidatedByCharacterSheetChange()`).
    func updatePresetCharacterSheet(
        _ newSheet: ShowCharacterSheet,
        for presetUID: UUID,
        actionName: String = "Edit Character Sheet",
        registersUndo: Bool = true,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.characterSheet
        guard previous != newSheet else { return }

        preset.characterSheet = newSheet
        try? container.mainContext.save()
        invalidateExportContext()

        guard registersUndo, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            model.updatePresetCharacterSheet(
                previous,
                for: presetUID,
                actionName: actionName,
                registersUndo: true,
                undoManager: undoManager
            )
        }
        undoManager.setActionName(actionName)
    }

    // MARK: - Confined Face Thumbnail Storage

    /// Reads a validated square PNG face thumbnail from `<base>/presets/<presetUID>/characters/<filename>`.
    func characterThumbnailData(filename: String, presetUID: UUID) -> Data? {
        CharacterThumbnailStorage.readPNGData(
            filename: filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )
    }

    /// Captures a frame from the active/linked episode media via `PsychoFrameTools.captureFrame`, crops a
    /// square face PNG strictly under `<base>/presets/<presetUID>/characters/<uuid>.png` (never `Cache/`),
    /// and binds it to the character in one `⌘Z` undo step.
    func captureCharacterFaceThumbnail(
        forCharacterID characterID: UUID,
        in presetUID: UUID,
        atMs preferredTimestampMs: Int? = nil,
        undoManager: UndoManager? = nil
    ) async -> String? {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }),
              let character = preset.characterSheet.character(byID: characterID)
        else { return "Character not found." }

        guard let target = resolveAuditionTarget(forPresetUID: presetUID, episodeTitle: character.firstAppearanceEpisode) else {
            return "No online episode video found for this show preset."
        }

        let captureMs: Int = {
            if let explicit = preferredTimestampMs, explicit >= 0 { return explicit }
            if let firstMs = character.firstAppearanceMs, firstMs >= 0 { return firstMs }
            if let selectedCue = selectedCueUID.flatMap({ fetchCue(uid: $0) }) {
                return max(0, (selectedCue.startMs + selectedCue.endMs) / 2)
            }
            if let clip = character.voiceProfiles.compactMap(\.representativeClip).first {
                return max(0, (clip.startMs + clip.endMs) / 2)
            }
            return 30_000
        }()

        let rootDir = presetAssetsRootDirectory
        let source = target.source
        do {
            let saved: (filename: String, data: Data) = try await Task.detached(priority: .userInitiated) {
                let time = RationalTime(rawPTS: Int64(max(0, captureMs)), timebase: Rational(1, 1_000))
                let frame = try await PsychoFrameTools.captureFrame(from: source, at: time)
                try Task.checkCancellation()
                return try CharacterThumbnailStorage.saveThumbnail(
                    from: frame,
                    rootDirectory: rootDir,
                    presetUID: presetUID
                )
            }.value

            applyCharacterThumbnailChange(
                newFilename: saved.filename,
                newPNGData: saved.data,
                forCharacterID: characterID,
                in: presetUID,
                actionName: "Capture Face Frame",
                undoManager: undoManager
            )
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return "Couldn’t capture face frame: \(error.localizedDescription)"
        }
    }

    func clearCharacterFaceThumbnail(
        forCharacterID characterID: UUID,
        in presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        applyCharacterThumbnailChange(
            newFilename: nil,
            newPNGData: nil,
            forCharacterID: characterID,
            in: presetUID,
            actionName: "Clear Face Thumbnail",
            undoManager: undoManager
        )
    }

    private func applyCharacterThumbnailChange(
        newFilename: String?,
        newPNGData: Data?,
        forCharacterID characterID: UUID,
        in presetUID: UUID,
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var sheet = preset.characterSheet
        guard let index = sheet.characters.firstIndex(where: { $0.id == characterID }) else { return }

        let previousFilename = sheet.characters[index].faceThumbnailFilename
        guard previousFilename != newFilename else { return }
        let previousData = previousFilename.flatMap {
            CharacterThumbnailStorage.readPNGData(filename: $0, rootDirectory: presetAssetsRootDirectory, presetUID: presetUID)
        }

        if let newFilename, let newPNGData {
            _ = try? CharacterThumbnailStorage.writePNGData(
                newPNGData,
                filename: newFilename,
                rootDirectory: presetAssetsRootDirectory,
                presetUID: presetUID
            )
        }
        if let previousFilename, previousFilename != newFilename {
            CharacterThumbnailStorage.deleteThumbnail(
                filename: previousFilename,
                rootDirectory: presetAssetsRootDirectory,
                presetUID: presetUID
            )
        }

        sheet.characters[index].faceThumbnailFilename = newFilename
        preset.characterSheet = sheet
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyCharacterThumbnailChange(
                newFilename: previousFilename,
                newPNGData: previousData,
                forCharacterID: characterID,
                in: presetUID,
                actionName: actionName,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: - Episode Speaker Discovery & Audition Resolution

    /// Returns per-episode speaker summaries (with WavLM centroids when Stage 1.5 produced them,
    /// falling back gracefully to Stage 1.5 disk cache or cue-synthesized metadata + representative clips).
    func episodeSpeakerCentroids(for jobUID: UUID) -> [EpisodeSpeakerCentroid] {
        guard let job = fetchJob(uid: jobUID) else { return [] }
        let cues = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign }
        let cueSpans = cues.compactMap { cue -> (speakerID: String, startMs: Int, endMs: Int)? in
            let label = cue.sttSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { return nil }
            return (label, cue.startMs, cue.endMs)
        }
        let synthesized = EpisodeSpeakerCentroid.synthesizedFromSegments(cueSpans)

        var stored = job.speakerCentroids
        if stored.isEmpty, !job.staleStages.contains(.stage15AudioSTT) {
            let identity = StageCacheManager.computeFingerprints(inputs: stageCacheInputs(for: job)).stage15
            stored = stageCache.loadStage15SpeakerCentroids(jobUID: jobUID, fingerprint: identity) ?? []
        }

        guard !stored.isEmpty else { return synthesized }

        // Merge live cue counts / labels with persisted WavLM embeddings so any newly labeled speakers appear too.
        var merged: [EpisodeSpeakerCentroid] = []
        var seen = Set<String>()
        for entry in stored {
            let key = Self.speakerKey(entry.speakerID)
            seen.insert(key)
            if let live = synthesized.first(where: { Self.speakerKey($0.speakerID) == key }) {
                merged.append(
                    EpisodeSpeakerCentroid(
                        speakerID: entry.speakerID,
                        embedding: entry.embedding,
                        segmentCount: max(entry.segmentCount, live.segmentCount),
                        totalDurationMs: max(entry.totalDurationMs, live.totalDurationMs),
                        representativeClip: entry.representativeClip ?? live.representativeClip
                    )
                )
            } else {
                merged.append(entry)
            }
        }
        for live in synthesized where !seen.contains(Self.speakerKey(live.speakerID)) {
            merged.append(live)
        }
        return merged
    }

    /// The index knows whether a line has a speaker, so a page that is drawn again does not have to fetch every line.
    func hasDiarizedSpeakers(for jobUID: UUID, in index: CueReviewIndex) -> Bool {
        guard let job = fetchJob(uid: jobUID) else { return false }
        return index.spokenEpisodes.contains(jobUID) || !job.speakerCentroids.isEmpty
    }

    /// Resolves a playable `PsychoFrame.MediaSource` + audio track ordinal for one job, or `nil` when offline.
    func resolveAuditionTarget(
        forJobUID jobUID: UUID
    ) -> (source: MediaSource, audioTrackOrdinal: Int, peaksStartSeconds: Double?)? {
        guard let job = fetchJob(uid: jobUID),
              let descriptor = job.resolvedMediaSourceDescriptor,
              let source = VoiceClipAuditionService.mediaSource(from: descriptor)
        else { return nil }

        let peaksStart: Double? = {
            if let cached = subCompareExtractedPeaksCache,
               cached.key.contains(job.effectiveMediaPath)
            {
                return VoiceClipAuditionService.seconds(from: cached.peaks.startTime)
            }
            return nil
        }()
        return (source, max(0, job.selectedAudioTrackIndex), peaksStart)
    }

    /// Resolves an online episode media source for a Show Preset (preferring a matching episode title).
    func resolveAuditionTarget(
        forPresetUID presetUID: UUID,
        episodeTitle: String? = nil
    ) -> (source: MediaSource, audioTrackOrdinal: Int, peaksStartSeconds: Double?)? {
        let jobs = fetchJobs()
        let matchingTitle: [ExtractionJob] = {
            guard let title = episodeTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return []
            }
            return jobs.filter { $0.title.caseInsensitiveCompare(title) == .orderedSame }
        }()
        let linked = jobs.filter { $0.presetUID == presetUID }
        let selected = selectedJobUID.flatMap { uid in jobs.first { $0.uid == uid } }
        let candidates = matchingTitle + linked + [selected].compactMap { $0 }

        var seen = Set<UUID>()
        for job in candidates where seen.insert(job.uid).inserted {
            if let target = resolveAuditionTarget(forJobUID: job.uid) {
                return target
            }
        }
        return nil
    }

    func toggleAuditionSpeakerClip(
        clipKey: String,
        jobUID: UUID,
        clip: RepresentativeVoiceClip
    ) {
        guard let target = resolveAuditionTarget(forJobUID: jobUID) else {
            voiceClipAudition.lastError = "Source media is offline. Relink the episode video to audition voice clips."
            return
        }
        voiceClipAudition.togglePlay(
            clipKey: clipKey,
            source: target.source,
            audioTrackOrdinal: target.audioTrackOrdinal,
            clip: clip,
            peaksStartSeconds: target.peaksStartSeconds
        )
    }

    func toggleAuditionVoiceProfile(
        clipKey: String,
        profile: CharacterVoiceProfile,
        presetUID: UUID
    ) {
        guard let clip = profile.representativeClip else { return }
        guard let target = resolveAuditionTarget(forPresetUID: presetUID, episodeTitle: profile.sampleEpisodeTitle) else {
            voiceClipAudition.lastError = "Source media is offline. Keep an episode for this show online to audition saved clips."
            return
        }
        voiceClipAudition.togglePlay(
            clipKey: clipKey,
            source: target.source,
            audioTrackOrdinal: target.audioTrackOrdinal,
            clip: clip,
            peaksStartSeconds: target.peaksStartSeconds
        )
    }

    // MARK: - Atomic Episode Speaker Assignment -> ASS Actor (`Name`) + Confirmed Enrollment (`⌘Z`)

    /// Applies confirmed episode speaker bindings in **ONE single atomic `⌘Z` undo step**:
    /// - Updates matching non-typeset cues' `SubtitleCue.sttSpeakerLabel` to each character's `canonicalName`
    ///   (flowing directly into `ASSExporter`'s `Name`/Actor field on `.ass` export).
    /// - Enrolls WavLM centroids **only** when `decision.isUserConfirmed && decision.enrollVoiceProfile`
    ///   (hard anti-contamination gate: `Unsure` or unchecked rows never mutate stored centroids).
    @discardableResult
    func applyEpisodeSpeakerBindings(
        _ decisions: [EpisodeSpeakerBindingDecision],
        forJobUID jobUID: UUID,
        presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> (updatedCueCount: Int, enrolledProfileCount: Int) {
        guard flushPendingCueEdits(),
              let job = fetchJob(uid: jobUID),
              let preset = fetchPresets().first(where: { $0.uid == presetUID })
        else { return (0, 0) }

        let previousSheet = preset.characterSheet
        var updatedSheet = previousSheet
        let allCues = fetchCues(for: jobUID)

        // Snapshot prior cue speaker labels for atomic ⌘Z undo/redo.
        var previousSpeakers: [UUID: SpeakerIdentity] = [:]
        var nextSpeakers: [UUID: SpeakerIdentity] = [:]
        var updatedCueCount = 0
        var enrolledProfileCount = 0

        for decision in decisions {
            let speakerID = decision.speakerID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !speakerID.isEmpty else { continue }

            // Resolve existing character or create a new unified Character Sheet entry.
            var resolvedCharacterID: UUID? = nil
            var canonicalName: String? = nil

            if let existingID = decision.targetCharacterID,
               let existing = updatedSheet.character(byID: existingID),
               !existing.canonicalName.isEmpty
            {
                resolvedCharacterID = existing.id
                canonicalName = existing.canonicalName
            } else if let rawNew = decision.newCharacterName?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawNew.isEmpty
            {
                if let match = updatedSheet.character(matchingName: rawNew) {
                    resolvedCharacterID = match.id
                    canonicalName = match.canonicalName
                } else {
                    let firstCueMs = allCues
                        .filter { !$0.isNoise && !$0.isSign && Self.isSpeaker(speakerID, of: $0) }
                        .map(\.startMs)
                        .min()
                    let created = CharacterSheetEntry(
                        canonicalName: rawNew,
                        firstAppearanceEpisode: job.title,
                        firstAppearanceMs: firstCueMs ?? decision.representativeClip?.startMs
                    )
                    updatedSheet.characters.append(created)
                    resolvedCharacterID = created.id
                    canonicalName = created.canonicalName
                }
            }

            guard let characterID = resolvedCharacterID,
                  let targetName = canonicalName,
                  !targetName.isEmpty
            else { continue }

            // Fill first-appearance metadata on existing character when still blank.
            if let charIdx = updatedSheet.characters.firstIndex(where: { $0.id == characterID }),
               updatedSheet.characters[charIdx].firstAppearanceEpisode == nil
            {
                let firstCueMs = allCues
                    .filter { !$0.isNoise && !$0.isSign && Self.isSpeaker(speakerID, of: $0) }
                    .map(\.startMs)
                    .min()
                updatedSheet.characters[charIdx].firstAppearanceEpisode = job.title
                updatedSheet.characters[charIdx].firstAppearanceMs = firstCueMs ?? decision.representativeClip?.startMs
            }

            // Update matching cues' `sttSpeakerLabel` -> ASS `Name` (Actor) field.
            for cue in allCues where !cue.isSign {
                let current = cue.sttSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isSpeaker(speakerID, of: cue), current != targetName else { continue }
                if previousSpeakers[cue.uid] == nil {
                    previousSpeakers[cue.uid] = SpeakerIdentity(cue)
                }
                if cue.sttRawSpeakerTag.isEmpty, let canonicalTag = MOSSSpeakerMappingEngine.canonicalTag(for: current) {
                    cue.sttRawSpeakerTag = canonicalTag
                }
                cue.sttSpeakerLabel = targetName
                nextSpeakers[cue.uid] = SpeakerIdentity(cue)
                updatedCueCount += 1
            }

            // Strictly gated WavLM centroid enrollment: NEVER runs unless explicitly confirmed AND checked.
            if decision.isUserConfirmed,
               decision.enrollVoiceProfile,
               let embedding = decision.embedding,
               !embedding.isEmpty
            {
                let enrolled = CharacterVoiceBankMatcher.enrollConfirmedSpeaker(
                    into: &updatedSheet,
                    characterID: characterID,
                    profileID: decision.targetProfileID,
                    newProfileLabel: decision.newProfileLabel,
                    embedding: embedding,
                    isUserConfirmed: true,
                    sampleEpisodeTitle: job.title,
                    representativeClip: decision.representativeClip
                )
                if enrolled != nil {
                    enrolledProfileCount += 1
                }
            }
        }

        let sheetChanged = updatedSheet != previousSheet
        guard updatedCueCount > 0 || sheetChanged else { return (0, 0) }

        if sheetChanged {
            preset.characterSheet = updatedSheet
        }
        try? container.mainContext.save()
        invalidateExportContext()

        if let undoManager {
            registerSpeakerBindingUndo(
                jobUID: jobUID,
                presetUID: presetUID,
                restoring: previousSpeakers,
                redoing: nextSpeakers,
                restoreSheet: previousSheet,
                redoSheet: updatedSheet,
                undoManager: undoManager
            )
        }

        return (updatedCueCount, enrolledProfileCount)
    }

    /// The name of a cue's speaker, with the tag that the name was given to.
    private struct SpeakerIdentity {
        var label: String
        var rawTag: String

        init(_ cue: SubtitleCue) { (label, rawTag) = (cue.sttSpeakerLabel, cue.sttRawSpeakerTag) }
    }

    /// `S01`, `[S01]` and `[s01]` are one speaker.
    private static func speakerKey(_ speakerID: String) -> String {
        MOSSSpeakerMappingEngine.canonicalTag(for: speakerID) ?? speakerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A line that has a name already is still one of the speaker whose tag it kept.
    private static func isSpeaker(_ speakerID: String, of cue: SubtitleCue) -> Bool {
        let key = speakerKey(speakerID)
        return speakerKey(cue.sttSpeakerLabel) == key || speakerKey(cue.sttRawSpeakerTag) == key
    }

    private func registerSpeakerBindingUndo(
        jobUID: UUID,
        presetUID: UUID,
        restoring: [UUID: SpeakerIdentity],
        redoing: [UUID: SpeakerIdentity],
        restoreSheet: ShowCharacterSheet,
        redoSheet: ShowCharacterSheet,
        undoManager: UndoManager
    ) {
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            let cues = model.fetchCues(for: jobUID)
            for cue in cues {
                if let speaker = restoring[cue.uid] {
                    (cue.sttSpeakerLabel, cue.sttRawSpeakerTag) = (speaker.label, speaker.rawTag)
                }
            }
            if let preset = model.fetchPresets().first(where: { $0.uid == presetUID }) {
                preset.characterSheet = restoreSheet
            }
            try? model.container.mainContext.save()
            model.invalidateExportContext()

            if let undoManager {
                model.registerSpeakerBindingUndo(
                    jobUID: jobUID,
                    presetUID: presetUID,
                    restoring: redoing,
                    redoing: restoring,
                    restoreSheet: redoSheet,
                    redoSheet: restoreSheet,
                    undoManager: undoManager
                )
            }
        }
        undoManager.setActionName("Assign Episode Speakers")
    }
}
