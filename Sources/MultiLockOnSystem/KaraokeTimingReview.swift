import Foundation
import MultiLockOnSystemKit
import Observation
import SwiftUI

// MARK: - 21q (S-181) Transient Line-Level Timing Review State (Never in Models.swift)

/// Stores line-level alignment diagnostics and session dismissals strictly in transient UI state,
/// keeping `Models.swift` and SwiftData schemas untouched.
@MainActor
@Observable
final class KaraokeTimingReviewState {
    /// Alignment suspect diagnostics keyed by `KaraokeLine.index`.
    private(set) var karaokeDiagnostics: [Int: KaraokeLineAlignmentDiagnostic] = [:]
    /// Karaoke line indices dismissed via **Mark Reviewed** for this session.
    private(set) var dismissedKaraokeLines: Set<Int> = []
    /// Karaoke line indices that failed or were flagged suspect in the last alignment run (drives **Retry Failed Lines**).
    private(set) var retryableKaraokeLines: Set<Int> = []

    /// Sub Review alignment suspect diagnostics keyed by `SubtitleCue.uid`.
    private(set) var cueDiagnostics: [UUID: KaraokeLineAlignmentDiagnostic] = [:]
    /// Sub Review cue UIDs dismissed via **Mark Reviewed** for this session.
    private(set) var dismissedCues: Set<UUID> = []
    /// Cached async check of whether an episode has an existing fingerprinted dry vocal stem on disk.
    private(set) var episodeHasDryStem: [UUID: Bool] = [:]

    func hasDryStem(for episode: UUID?) -> Bool {
        episode.flatMap { episodeHasDryStem[$0] } ?? false
    }

    func setHasDryStem(_ value: Bool, for episode: UUID) {
        if episodeHasDryStem[episode] != value {
            episodeHasDryStem[episode] = value
        }
    }

    // MARK: Karaoke Page

    func resetKaraoke() {
        karaokeDiagnostics = [:]
        dismissedKaraokeLines = []
        retryableKaraokeLines = []
    }

    func setKaraokeRunDiagnostics(_ diagnostics: [Int: KaraokeLineAlignmentDiagnostic]) {
        let suspectOnly = diagnostics.filter { $0.value.isSuspect }
        karaokeDiagnostics = suspectOnly
        dismissedKaraokeLines = []
        retryableKaraokeLines = Set(suspectOnly.keys)
    }

    func updateKaraokeDiagnostics(_ updates: [Int: KaraokeLineAlignmentDiagnostic?]) {
        for (lineIndex, diagnostic) in updates {
            if let diagnostic, diagnostic.isSuspect {
                karaokeDiagnostics[lineIndex] = diagnostic
                retryableKaraokeLines.insert(lineIndex)
                dismissedKaraokeLines.remove(lineIndex)
            } else {
                karaokeDiagnostics.removeValue(forKey: lineIndex)
                retryableKaraokeLines.remove(lineIndex)
                dismissedKaraokeLines.remove(lineIndex)
            }
        }
    }

    /// Manual timing edits clear the line's alignment suspect flag (overlaps still recompute live from timestamps).
    func clearSuspectFlag(forKaraokeLine index: Int) {
        karaokeDiagnostics.removeValue(forKey: index)
        retryableKaraokeLines.remove(index)
    }

    func markReviewed(karaokeLine index: Int) {
        dismissedKaraokeLines.insert(index)
        retryableKaraokeLines.remove(index)
    }

    func karaokeFlags(for lines: [KaraokeLine]) -> [KaraokeTimingReviewFlag<Int>] {
        let spans = lines.enumerated().map { offset, line in
            KaraokeTimedSpan(id: line.index, startMs: line.startMs, endMs: line.endMs, orderIndex: offset, lane: line.vocalLane)
        }
        return KaraokeTimingReviewEngine.orderedFlags(
            spans: spans,
            diagnostics: karaokeDiagnostics,
            dismissed: dismissedKaraokeLines
        )
    }

    func karaokeFlagMap(for lines: [KaraokeLine]) -> [Int: KaraokeTimingReviewFlag<Int>] {
        Dictionary(uniqueKeysWithValues: karaokeFlags(for: lines).map { ($0.id, $0) })
    }

    /// Active (non-dismissed) line indices eligible for **Retry Failed Lines** in `document`.
    func retryableKaraokeIndices(in document: KaraokeDocument?) -> Set<Int> {
        guard let document else { return [] }
        let valid = Set(document.lines.map(\.index))
        return retryableKaraokeLines.intersection(valid).subtracting(dismissedKaraokeLines)
    }

    // MARK: Sub Review

    func updateCueDiagnostics(_ updates: [UUID: KaraokeLineAlignmentDiagnostic?]) {
        for (uid, diagnostic) in updates {
            if let diagnostic, diagnostic.isSuspect {
                cueDiagnostics[uid] = diagnostic
                dismissedCues.remove(uid)
            } else {
                cueDiagnostics.removeValue(forKey: uid)
                dismissedCues.remove(uid)
            }
        }
    }

    func clearSuspectFlag(forCue uid: UUID) {
        cueDiagnostics.removeValue(forKey: uid)
    }

    func clearSuspectFlags(forCues uids: Set<UUID>) {
        for uid in uids { cueDiagnostics.removeValue(forKey: uid) }
    }

    func markReviewed(cue uid: UUID) {
        dismissedCues.insert(uid)
    }

    /// Ordered overlapping/suspect flags for karaoke cues in Sub Review. Empty when no karaoke timing is active.
    func cueFlags(for cues: [SubtitleCue]) -> [KaraokeTimingReviewFlag<UUID>] {
        let karaokeCues = cues.filter { cue in
            !cue.isNoise && (cue.song.isKaraoke || !cue.karaokeRaw.isEmpty || cueDiagnostics[cue.uid] != nil)
        }
        guard !karaokeCues.isEmpty else { return [] }
        let spans = karaokeCues.enumerated().map { offset, cue in
            KaraokeTimedSpan(id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, orderIndex: offset)
        }
        return KaraokeTimingReviewEngine.orderedFlags(
            spans: spans,
            diagnostics: cueDiagnostics,
            dismissed: dismissedCues
        )
    }
}

// MARK: - AppModel Navigation, Review Dismissal & Retry Availability

extension AppModel {
    var karaokeTimingReview: KaraokeTimingReviewState { subReviewTools.timingReview }

    /// Jumps to the next (`step > 0`) or previous (`step < 0`) overlapping/suspect line on the Karaoke page,
    /// switching to `.lines` and scrolling smoothly to the line if needed.
    @discardableResult
    func jumpToSuspectKaraokeLine(by step: Int) -> Int? {
        guard let document = karaokeDocument else { return nil }
        let flags = karaokeTimingReview.karaokeFlags(for: document.lines)
        guard !flags.isEmpty else { return nil }
        let currentPos: (startMs: Int, orderIndex: Int)? = karaokeSelectedLineIndex.flatMap { selected in
            guard let offset = document.lines.firstIndex(where: { $0.index == selected }) else { return nil }
            return (document.lines[offset].startMs, offset)
        }
        guard let target = KaraokeTimingReviewEngine.nextTarget(
            in: flags, from: karaokeSelectedLineIndex, currentPosition: currentPos, step: step
        ) else { return nil }
        selectKaraokeLine(target)
        karaokeSound.jump = .line(target)
        return target
    }

    /// Dismisses the line's overlap/suspect flag for the current session.
    func markKaraokeLineReviewed(_ index: Int) {
        karaokeTimingReview.markReviewed(karaokeLine: index)
    }

    /// Jumps to the next (`step > 0`) or previous (`step < 0`) overlapping/suspect karaoke cue in Sub Review.
    @discardableResult
    func jumpToSuspectSubReviewCue(by step: Int, in cues: [SubtitleCue]) -> UUID? {
        let flags = karaokeTimingReview.cueFlags(for: cues)
        guard !flags.isEmpty else { return nil }
        let currentPos: (startMs: Int, orderIndex: Int)? = selectedCueUID.flatMap { uid in
            guard let offset = cues.firstIndex(where: { $0.uid == uid }) else { return nil }
            return (cues[offset].startMs, offset)
        }
        guard let target = KaraokeTimingReviewEngine.nextTarget(
            in: flags, from: selectedCueUID, currentPosition: currentPos, step: step
        ) else { return nil }
        goToCue(target)
        return target
    }

    func markSubReviewCueReviewed(_ uid: UUID) {
        karaokeTimingReview.markReviewed(cue: uid)
    }

    /// Computes retry menu availability without mutating saved global `karaokePipeline` settings.
    func karaokeRetryAvailability(
        for texts: [String],
        episode: UUID?,
        hasExistingDryStem: Bool? = nil
    ) -> KaraokeTimingRetryAvailability {
        karaokePipeline.retryAvailability(
            for: texts,
            language: songLanguage(episode),
            statuses: modelCache.statuses,
            downloadingModelID: modelCache.downloadingModelID,
            hasExistingDryStem: hasExistingDryStem ?? karaokeTimingReview.hasDryStem(for: episode)
        )
    }

    /// Asynchronously probes whether `episode` has a valid dry vocal stem on disk and caches the flag
    /// in transient review state so menu rendering stays off-disk at 120 Hz.
    func refreshEpisodeDryStemAvailability(for episode: UUID?) async {
        guard let episode else { return }
        let source = await episodeSound(of: episode)
        let found = await existingEpisodeDrySeparator(for: episode, source: source) != nil
        guard !Task.isCancelled else { return }
        karaokeTimingReview.setHasDryStem(found, for: episode)
    }

    /// Checks whether `episode` already has a valid fingerprinted dry vocal stem on disk (for instant reuse
    /// during **Retry on Isolated Vocals** without re-separating).
    func existingEpisodeDrySeparator(
        for episode: UUID?,
        source: AudioPCMSource
    ) async -> (model: KaraokeVocalIsolationModel, dereverb: KaraokeDereverbModel?)? {
        guard let episode, source.prefersCachedWAV, let wav = source.cachedWavURL else { return nil }
        let folder = stageCache.stage15VocalIsolatedDirectory(for: episode, create: false)
        let videoPath = source.videoURL?.path
        let trackIndex = source.audioTrackIndex
        return await BackgroundIO.run {
            let fingerprint = AudioTrackExtractor.vocalStemSourceFingerprint(
                inputWavURL: wav, videoPath: videoPath, track: trackIndex
            )
            guard AudioTrackExtractor.matchesVocalIsolatedDirectory(folder, expectedFingerprint: fingerprint) else {
                return nil
            }
            for model in KaraokeVocalIsolationModel.allCases where model != .rawMix {
                for dereverb in [KaraokeDereverbModel.bsRoformer, nil] as [KaraokeDereverbModel?] {
                    var candidate = KaraokePipelineConfiguration()
                    candidate.vocalIsolation = model
                    candidate.dereverb = dereverb
                    if let name = candidate.dryStemFileName,
                       AudioTrackExtractor.isValidWaveFile(at: folder.appending(path: name)) {
                        return (model, dereverb)
                    }
                }
            }
            return nil
        }
    }
}

// MARK: - Compact Retry Timing Menu & Suspect Lines Jump Bar

/// Keep the draft local until Return, Done or Clear makes a single undoable edit.
struct KaraokeSungReadingButton: View {
    let syllable: KaraokeSyllable
    let commit: (String) -> Void
    @State private var isPresented = false
    @State private var draft = ""

    var body: some View {
        Button("Sung Reading", systemImage: "waveform") {
            draft = syllable.sungReading ?? ""
            isPresented = true
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(syllable.sungReading == nil ? Color.secondary : Palette.accent)
        .accessibilityValue(syllable.sungReading ?? "Default")
        .help(syllable.sungReading.map { "Sung Reading (\($0))" } ?? "Set a Sung Reading for this syllable")
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: Space.sm) {
                TextField("Sung Reading", text: $draft, prompt: Text(syllable.romaji.isEmpty ? syllable.text : syllable.romaji))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { save(draft) }
                Text("Only forced alignment uses this pronunciation. Displayed lyrics, Romaji and ASS export stay the same.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Clear") { save("") }
                        .disabled(syllable.sungReading == nil && draft.isEmpty)
                    Spacer()
                    Button("Done") { save(draft) }
                }
            }
            .padding(Space.lg)
            .frame(width: LayoutMetric.inspectorIdeal)
        }
    }

    private func save(_ reading: String) {
        isPresented = false
        commit(reading)
    }
}

/// Reusable menu items for **Retry Timing** on a Karaoke line or Sub Review cue selection.
struct KaraokeRetryTimingMenuItems: View {
    let availability: KaraokeTimingRetryAvailability
    let retryLabel: String
    let isDisabled: Bool
    let onRetry: (KaraokeTimingRetryOverride) -> Void

    var body: some View {
        Button(retryLabel, systemImage: "arrow.clockwise") {
            onRetry(KaraokeTimingRetryOverride())
        }
        .disabled(isDisabled)
        .help("Re-align using the active \(availability.activeAligner.title) aligner (undo with ⌘Z)")

        Button(availability.otherAlignerMenuTitle, systemImage: "cpu") {
            onRetry(KaraokeTimingRetryOverride(aligner: availability.otherAligner))
        }
        .disabled(isDisabled || !availability.isOtherAlignerInstalled)
        .help(availability.otherAlignerHelp)

        Divider()

        if availability.showsRetryOnIsolatedVocals {
            Button(availability.isolatedVocalsMenuTitle, systemImage: "waveform.and.mic") {
                onRetry(KaraokeTimingRetryOverride(
                    isolatesVocals: true,
                    vocalIsolationModel: availability.preferredSeparator
                ))
            }
            .disabled(isDisabled || !availability.canRetryOnIsolatedVocals)
            .help(availability.isolatedVocalsHelp)
        }

        if availability.showsRetryOnRawMix {
            Button("Retry on Raw Mix", systemImage: "waveform") {
                onRetry(KaraokeTimingRetryOverride(isolatesVocals: false))
            }
            .disabled(isDisabled)
            .help(availability.rawMixHelp)
        }
    }
}

/// Compact **Suspect Lines** jump bar shown in Karaoke **Lines** and in Sub Review when karaoke timing is active.
struct KaraokeSuspectJumpBar<ID: Hashable & Sendable>: View {
    let flags: [KaraokeTimingReviewFlag<ID>]
    let selectedID: ID?
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onMarkReviewed: (ID) -> Void

    private var currentFlagIndex: Int? {
        guard let selectedID else { return nil }
        return flags.firstIndex { $0.id == selectedID }
    }

    private var activeFlag: KaraokeTimingReviewFlag<ID>? {
        if let idx = currentFlagIndex { return flags[idx] }
        return flags.first
    }

    private var positionLabel: String {
        if let idx = currentFlagIndex {
            return "\(idx + 1) of \(flags.count)"
        }
        return "\(flags.count) \(flags.count == 1 ? "line" : "lines")"
    }

    var body: some View {
        if let flag = activeFlag {
            let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            HStack(spacing: Space.sm) {
                Label("Suspect Lines", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Surface.warning)

                Text(positionLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                StatusBadge(
                    title: flag.badgeTitle,
                    symbol: flag.isOverlapping && !flag.isSuspect ? "rectangle.on.rectangle.angled" : "exclamationmark.circle.fill",
                    tone: .warning
                )
                .help(flag.reasonSummary)

                if !flag.reasonSummary.isEmpty {
                    Text(flag.reasonSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(flag.reasonSummary)
                }

                Spacer(minLength: Space.sm)

                Button {
                    onPrevious()
                } label: {
                    Label("Previous", systemImage: "chevron.up")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Jump to the previous overlapping or suspect line")

                Button {
                    onNext()
                } label: {
                    Label("Next Suspect", systemImage: "chevron.down")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Jump to the next overlapping or suspect line")

                Button("Mark Reviewed", systemImage: "checkmark") {
                    onMarkReviewed(flag.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Dismiss this line's overlap or suspect flag for this session")
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(Surface.warningFill, in: shape)
            .overlay(shape.strokeBorder(Surface.warning.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Suspect Lines: \(positionLabel), \(flag.badgeTitle)")
        }
    }
}

/// Leaf view in Sub Review so `STTCompareWorkspace` does not re-render on transient karaoke review changes.
struct SubReviewKaraokeSuspectBar: View {
    @Environment(AppModel.self) private var model
    let episodeCues: [SubtitleCue]

    var body: some View {
        let flags = model.karaokeTimingReview.cueFlags(for: episodeCues)
        if !flags.isEmpty {
            KaraokeSuspectJumpBar(
                flags: flags,
                selectedID: model.selectedCueUID,
                onPrevious: { model.jumpToSuspectSubReviewCue(by: -1, in: episodeCues) },
                onNext: { model.jumpToSuspectSubReviewCue(by: 1, in: episodeCues) },
                onMarkReviewed: { model.markSubReviewCueReviewed($0) }
            )
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.xs)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
