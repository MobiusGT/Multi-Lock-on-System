import MultiLockOnSystemKit
import SwiftUI

/// 20n-QA8: says when the transcript on screen was made by an earlier version, with other settings or for cues that moved since.
extension AppModel {
    /// Compares the stored transcript of an episode with its settings and cues of now. Only reads: a new run is up to the user.
    func refreshTranscriptStatus(for jobUID: UUID, cues: [SubtitleCue]) async {
        guard let job = fetchJob(uid: jobUID), !job.isOfflineSample, job.enableAudioCrossCheck, job.hasAudioMedia,
              cues.contains(where: \.hasSTTResults) else {
            setOutdatedTranscript(nil, for: jobUID)
            return
        }
        let inputs = stageCacheInputs(for: job)
        guard inputs.engines.stage15Engine != .disabled else {
            setOutdatedTranscript(nil, for: jobUID)
            return
        }
        let spans = transcriptCueSpans(of: cues), isMarkedStale = job.staleStages.contains(.stage15AudioSTT), cache = stageCache
        await waitForCacheWrites()
        let status = await BackgroundIO.run {
            cache.stage15TranscriptStatus(
                jobUID: jobUID, fingerprint: StageCacheManager.computeFingerprints(inputs: inputs).stage15,
                cueSpans: spans, isMarkedStale: isMarkedStale
            )
        }
        guard !Task.isCancelled else { return }
        setOutdatedTranscript(status.flatMap { $0.isOutdated ? $0.hasOtherSettings ? 0 : $0.retimedCueCount : nil }, for: jobUID)
    }

    /// Views read this, so it only changes when the answer does.
    func setOutdatedTranscript(_ retimedCues: Int?, for jobUID: UUID) {
        if outdatedTranscripts[jobUID] != retimedCues { outdatedTranscripts[jobUID] = retimedCues }
    }

    /// Nothing while a stage runs, because the button could not start another one.
    func transcriptNotice(for jobUID: UUID) -> EpisodeNotice? {
        guard let retimed = outdatedTranscripts[jobUID], !isExtracting, !isBatchRunning else { return nil }
        let failure = fetchJob(uid: jobUID)?.status == .failed ? extractionErrorMessage : nil
        return .outdatedTranscript(retimedCues: retimed, failure: failure) { [weak self] in
            self?.startStage15Extraction(for: jobUID, forceRerun: false)
        }
    }
}

/// Looks again when a line, the settings or a cache change. A view of its own, so the page does not read what changes with each letter.
struct TranscriptStatusFollower: View {
    @Environment(AppModel.self) private var model
    let jobUID: UUID?
    let cues: [SubtitleCue]
    let index: CueReviewIndex

    private struct Key: Equatable {
        let jobUID: UUID?
        let revision, count, cacheRevision: Int
        let engines: EngineConfiguration
    }

    var body: some View {
        Color.clear.task(id: Key(
            jobUID: jobUID, revision: index.revision, count: cues.count, cacheRevision: model.cacheRevision, engines: model.engines.configuration
        )) {
            guard let jobUID else { return }
            // A letter or a drag of an edge changes the lines many times. The answer waits for a pause.
            do {
                try await Task.sleep(for: .milliseconds(300))
                try await model.waitForPauseInTyping()
            } catch { return }
            await model.refreshTranscriptStatus(for: jobUID, cues: cues.filter { $0.modelContext != nil && $0.jobUID == jobUID })
        }
    }
}
