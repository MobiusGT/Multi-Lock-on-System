import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Progress or result of Auto-Detect Zones for one job.
struct CaptureZoneDetectionStatus: Equatable {
    enum Phase: Equatable {
        case running(finished: Int, total: Int)
        case found(String)
        case notFound(String)
        case failed(String)
    }

    let jobUID: UUID
    var phase: Phase

    var isRunning: Bool {
        if case .running = phase { true } else { false }
    }
}

// MARK: - Auto-Detect Zones (opt-in, runs only on click)

extension AppModel {
    func autoDetectCaptureZones(
        for jobUID: UUID, mode: CaptureZoneScanMode = .standard, undoManager: UndoManager? = nil
    ) {
        cancelCaptureZoneDetection()
        guard let job = fetchJob(uid: jobUID), let preset = resolvedPreset(for: job) else { return }
        guard job.durationSeconds > 0, let source = theaterQCMediaSource(for: .job(jobUID)) else {
            captureZoneStatus = .init(jobUID: jobUID, phase: .failed("The source video is offline. Relink it, then try again."))
            return
        }
        let times = mode.sampleTimes(duration: job.durationSeconds, frameRate: job.frameRate)
        let presetUID = preset.uid
        let masks = preset.exclusionMasks.map(\.rect)
        let runID = UUID()
        captureZoneRunID = runID
        captureZoneStatus = .init(jobUID: jobUID, phase: .running(finished: 0, total: times.count))

        captureZoneTask = Task { [weak self, weak undoManager] in
            do {
                let detection = try await CaptureZoneSampler.detect(
                    times: times, exclusionMasks: masks, frames: CaptureZoneSampler.frames(from: source, mode: mode)
                ) { [weak self] finished, total in
                    await self?.updateCaptureZoneProgress(runID, finished: finished, total: total)
                }
                guard let self, !Task.isCancelled, captureZoneRunID == runID else { return }
                captureZoneTask = nil
                // The job may have been deleted or moved to another preset while frames were read.
                guard let job = fetchJob(uid: jobUID), resolvedPreset(for: job)?.uid == presetUID else {
                    captureZoneStatus = nil
                    return
                }
                applyDetectedZones(detection, for: presetUID, undoManager: undoManager)
                captureZoneStatus?.phase = detection.foundSubtitles ? .found(detection.summary) : .notFound(detection.summary)
            } catch {
                guard let self, captureZoneRunID == runID else { return }
                captureZoneTask = nil
                captureZoneStatus = Task.isCancelled || error is CancellationError
                    ? nil : .init(jobUID: jobUID, phase: .failed(error.localizedDescription))
            }
        }
    }

    func cancelCaptureZoneDetection() {
        captureZoneRunID = UUID()
        captureZoneTask?.cancel()
        captureZoneTask = nil
        captureZoneStatus = nil
    }

    private func updateCaptureZoneProgress(_ runID: UUID, finished: Int, total: Int) {
        guard captureZoneRunID == runID, case .running(let shown, _) = captureZoneStatus?.phase, finished > shown else { return }
        captureZoneStatus?.phase = .running(finished: finished, total: total)
    }

    /// Applies every detected zone in one save and one Undo step. A band without recurring text keeps its
    /// current zone, because samples cannot prove that a video never uses it.
    func applyDetectedZones(_ detection: CaptureZoneDetection, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard detection.foundSubtitles, let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        setZones(
            bottom: detection.bottomZone ?? preset.bottomZone,
            top: detection.topZone ?? preset.topZone,
            hasTop: preset.hasTopZone || detection.topZone != nil,
            for: presetUID, undoManager: undoManager
        )
        selectedOverlayRegion = detection.bottomZone != nil ? .bottomZone : .topZone
    }

    private func setZones(
        bottom: NormalizedRect, top: NormalizedRect, hasTop: Bool, for presetUID: UUID, undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = (bottom: preset.bottomZone, top: preset.topZone, hasTop: preset.hasTopZone)
        guard previous != (bottom, top, hasTop) else { return }
        preset.bottomZone = bottom
        preset.topZone = top
        preset.hasTopZone = hasTop
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setZones(
                bottom: previous.bottom, top: previous.top, hasTop: previous.hasTop,
                for: presetUID, undoManager: undoManager
            )
        }
        undoManager?.setActionName("Auto-Detect Zones")
    }
}
