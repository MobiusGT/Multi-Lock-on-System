import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19c The subtitle on the video

/// What the video of a line shows on its picture: the line as the `.ass` export writes it, with the styles of its Show Preset, and
/// the karaoke that was aligned to the same video.
nonisolated struct LineSubtitle: Equatable, Sendable {
    var cue: ExportableSubtitleCue
    /// 19d-3b: with the songs of the episode, at the times of the lines and not of the player.
    var options: SubtitleExportOptions
    /// 19d-3b: the times of the line without the frames of the player.
    var times = 0...0
    var playerOffsetMs = 0
    /// 19d-3b: a template that someone tries out on the line.
    var template: KaraokeTemplateChoice?
    var video = KaraokeVideoShape()

    /// Nil when there is nothing to show, as for noise or a line without text.
    @concurrent
    func script() async -> String? {
        var isShown = !cue.isNoise && !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, options = options
        if isShown, let template, let block = ImportedKaraokeBlock(
            cues: [cue], preset: template.preset, primaryHex: template.primaryHex, accentHex: template.accentHex, options: options
        ), let made = try? await ImportedKaraokeBlockEngine.reapply(block, video: video) {
            (options.importedKaraoke, isShown) = ([made.block], false)
        } else if !options.importedKaraoke.isEmpty {
            isShown = isShown && !options.importedKaraoke.contains {
                $0.shows(text: cue.text, startMs: times.lowerBound, endMs: times.upperBound, pauseBeforeMs: cue.karaoke?.pauseBeforeMs ?? 0, cueID: cue.cueID)
            }
            // The effect of a whole song can have tens of thousands of rows, and the video of a line shows a few seconds.
            let around = max(0, times.lowerBound - 2_000)...times.upperBound + 2_000
            options.importedKaraoke = options.importedKaraoke.map { song in
                var song = song.excerpt(around)
                song.shift(byMs: -playerOffsetMs)
                return song
            }
        }
        let hasSong = options.importedKaraoke.contains { !$0.effects.isEmpty }
        return isShown || hasSong || options.assStyleMerge != nil ? ASSExporter.render(isShown ? [cue] : [], options: options) : nil
    }
}

/// 19i: another line of the episode, at the times of the player.
nonisolated struct KaraokeNeighbor: Equatable, Sendable {
    let uid: UUID
    let cue: ExportableSubtitleCue
}

extension LineSubtitle {
    /// 19i: when the line can be seen. With a choreography, that is before and after its own times.
    nonisolated var shownTimes: ClosedRange<Int> {
        let leads = (cue.karaoke?.animation ?? .none).shownLeads(startMs: cue.startMs)
        return cue.startMs - leads.inMs...max(cue.startMs, cue.endMs) + leads.outMs
    }
}

extension AppModel {
    /// The times of a line as its video counts them. The player waits at the frame that is on screen when the line starts, so the
    /// line shows from the start of that frame on, and at none before it.
    func lineSubtitleTimes(of cue: SubtitleCue) -> ClosedRange<Int> {
        let timeline = episodeFrames(of: cue.jobUID).timeline
        let start = min(cue.startMs, timeline.startMs(ofFrame: timeline.frameIndex(atMs: cue.startMs)))
        // `.ass` counts hundredths of a second, and the frame may have started a part of a millisecond before its rounded time.
        let shown = max(0, (timeline.playerMs(forMs: start) - 1) / 10 * 10)
        return shown...max(shown + 10, timeline.playerMs(forMs: cue.endMs))
    }

    /// The line as its video shows it. 19d: timed syllables stay with the sound, although the line shows from the start of a frame.
    func lineSubtitleCue(of cue: SubtitleCue) -> ExportableSubtitleCue {
        let times = lineSubtitleTimes(of: cue), start = episodeFrames(of: cue.jobUID).timeline.playerMs(forMs: cue.startMs)
        var line = ExportableSubtitleCue(record: cue)
        (line.startMs, line.endMs, line.frameTiming, line.karaoke) = (times.lowerBound, times.upperBound, nil, shownKaraoke(of: cue))
        line.karaoke = line.karaoke?.moved(startByMs: times.lowerBound - start)
        return line
    }

    /// 19i: the lines that a line with a choreography waits for and takes turns with: all the sung ones, and the others close by.
    func karaokeNeighbors(of cue: SubtitleCue) -> [KaraokeNeighbor] {
        let around = cue.startMs - 3_000...max(cue.startMs, cue.endMs) + 3_000
        return fetchCues(for: cue.jobUID).filter { other in
            other.uid != cue.uid && !other.isNoise && (!other.karaokeRaw.isEmpty || other.startMs <= around.upperBound && other.endMs >= around.lowerBound)
        }.map { other in
            let times = lineSubtitleTimes(of: other)
            var line = ExportableSubtitleCue(record: other)
            (line.startMs, line.endMs, line.frameTiming) = (times.lowerBound, times.upperBound, nil)
            return KaraokeNeighbor(uid: other.uid, cue: line)
        }
    }

    /// As they are written now, or while someone tries out an animation on them.
    func karaokeContext(_ neighbors: [KaraokeNeighbor]) -> [ExportableSubtitleCue] {
        neighbors.map { neighbor in
            var line = neighbor.cue
            line.karaoke = shownKaraoke(line.karaoke, of: neighbor.uid, text: line.text, durationMs: line.endMs - line.startMs)
            return line
        }
    }

    /// How the lines of an episode look in the export. The global timing offset of a Show Preset is for another release, so it is
    /// left out.
    func lineSubtitleOptions(of jobUID: UUID) -> SubtitleExportOptions? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let preset = resolvedPreset(for: job), speakers = preset?.characterSheet.speakerDialogueStyleOverrides ?? [:]
        var style = preset?.assStyleOptions ?? .default
        style.globalTimingOffsetMs = 0
        var options = SubtitleExportOptions(
            videoWidth: job.videoWidth, videoHeight: job.videoHeight, title: job.title, assStyle: style,
            assStyleProfile: preset?.assStyleProfile, speakerStyleOverrides: speakers.isEmpty ? nil : speakers
        )
        if let importedDoc = job.importedSubtitleDocument {
            options.importedASSHeader = importedDoc.assHeader
            if let pkg = importedDoc.nonDialoguePackage, !pkg.isEmpty {
                options.assStyleMerge = ASSMergeInput(package: pkg)
            }
        }
        return options
    }

    /// The karaoke of the video of an episode, if it was aligned.
    func lineKaraoke(of jobUID: UUID) -> KaraokeMergeSnapshot? {
        guard let karaoke = karaokeMergeSnapshot(), let job = fetchJob(uid: jobUID), karaoke.matches(mediaPath: job.effectiveMediaPath)
        else { return nil }
        return karaoke
    }
}

/// Keeps the line in view on its video while someone types, tags or moves it. The engine draws it in a layer on the picture, with
/// the same zoom and place. This is a view of its own, because it follows every key press and the video does not have to.
struct LineSubtitles: View {
    /// On until someone turns it off in **Display**, for a video that has the subtitles in its picture already. 19d-2: the Karaoke
    /// page follows it too.
    static let storageKey = "sttCompare.showsSubtitleOnVideo"

    @Environment(AppModel.self) private var model
    @Environment(\.lineVideoOwner) private var owner
    @AppStorage(Self.storageKey) private var isOn = true
    let cue: SubtitleCue
    @State private var look = Look()

    /// What stays the same while the text of a line changes.
    private final class Look {
        var line: UUID?
        var karaokeRevision: UInt64?
        /// Of the karaoke style. The engine looks for a font only when it is told to.
        var font: String?
        var options: SubtitleExportOptions?
        var karaoke: KaraokeMergeSnapshot?
        var package: ASSMergeInput?
        /// 19d-3b: the size of the script that `package` is for.
        var size: [Int] = []
    }

    private struct Shown: Equatable {
        let line: UUID
        let jobUID: UUID
        let cue: ExportableSubtitleCue
        /// 19d-3b: where the line is without the frames of the player, the songs of the episode, and a template that is tried out.
        let times: ClosedRange<Int>
        let songs: Int
        let karaokeRevision: UInt64
        let template: KaraokeTemplateChoice?
    }

    var body: some View {
        let shown = shown
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: shown) { await draw(shown) }
            .onDisappear { if ownsVideo { model.galleryPlayer.clearLiveASSScript() } }
    }

    /// 19d-2: a sheet and the page below it share one player. The one that gave it away must not wipe what the other one draws.
    private var ownsVideo: Bool { !model.isGalleryVideoAway(from: owner) }

    /// Nil while there is no video to draw on.
    private var shown: Shown? {
        guard isOn, ownsVideo, model.isGalleryVideoReady else { return nil }
        let draft = model.subReviewTools.animations.draft
        return Shown(
            line: cue.uid, jobUID: cue.jobUID, cue: model.lineSubtitleCue(of: cue),
            times: cue.startMs...max(cue.startMs, cue.endMs), songs: model.subReviewTools.songs.revision,
            karaokeRevision: model.exportRevision,
            template: draft?.lines.contains(cue.uid) == true ? draft?.template : nil
        )
    }

    private func draw(_ shown: Shown?) async {
        let player = model.galleryPlayer
        guard let shown else {
            look.line = nil
            if ownsVideo { player.clearLiveASSScript() }
            return
        }
        let isNew = look.line != shown.line, font = shown.cue.karaoke?.style.fontName
        // While someone types, the picture follows a moment later, in a frame of its own.
        if !isNew { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        if isNew || look.karaokeRevision != shown.karaokeRevision {
            await readLook(of: shown)
            guard !Task.isCancelled else { return }
            look.karaokeRevision = shown.karaokeRevision
        }
        guard !Task.isCancelled, var options = look.options else { return }
        if let karaoke = look.karaoke, look.package != nil {
            var source = shown.cue
            (source.startMs, source.endMs) = (shown.times.lowerBound, shown.times.upperBound)
            if karaoke.covers(source) { options.commentedKaraokeCueUIDs.insert(shown.line) }
        }
        options.importedKaraoke = model.karaokeSongs(of: shown.jobUID)
        // 19i: a line without syllables can follow one that has a choreography.
        if shown.cue.karaoke?.animation.choreography != nil || shown.cue.karaoke == nil && !cue.song.isEmpty {
            options.karaokeContext = model.karaokeContext(model.karaokeNeighbors(of: cue))
        }
        let timeline = model.episodeFrames(of: shown.jobUID).timeline
        let script = await LineSubtitle(
            cue: shown.cue, options: options, times: shown.times, playerOffsetMs: Int((timeline.playerOffset * 1_000).rounded()), template: shown.template,
            video: KaraokeVideoShape(width: options.videoWidth, height: options.videoHeight, framesPerSecond: model.fetchJob(uid: shown.jobUID)?.frameRate)
        ).script()
        guard !Task.isCancelled else { return }
        if let script { player.setLiveASSScript(script, findsFonts: isNew || look.font != font) } else { player.clearLiveASSScript() }
        (look.line, look.font) = (shown.line, font)
    }

    private func readLook(of shown: Shown) async {
        await model.loadKaraokeSongs(of: shown.jobUID)
        look.options = model.lineSubtitleOptions(of: shown.jobUID)
        look.options?.importedKaraoke = model.karaokeSongs(of: shown.jobUID)
        let karaoke = model.lineKaraoke(of: shown.jobUID), size = look.options?.importedKaraoke.first.map { [$0.playResX, $0.playResY] } ?? []
        if karaoke != look.karaoke || karaoke == nil || look.size != size {
            look.package = nil
            look.karaoke = nil
            look.size = size
            if let karaoke, let options = look.options {
                let package = await karaoke.package(for: options)
                guard !Task.isCancelled else { return }
                let offset = Int((model.episodeFrames(of: shown.jobUID).timeline.playerOffset * 1_000).rounded())
                (look.karaoke, look.package) = (karaoke, package.isEmpty ? nil : ASSMergeInput(package: package, trackOffsetMs: -offset))
            }
        }
        if let package = look.package {
            look.options?.assStyleMerge = package
        }
    }
}
