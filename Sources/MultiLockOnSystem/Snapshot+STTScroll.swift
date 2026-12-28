import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18h: how long the main thread is busy for each frame while STT Compare scrolls. `APP_SNAPSHOT_PAGES=stt-scroll` prints it and
/// takes no pictures.
extension Snapshot {
    static let measuresScrolling = ProcessInfo.processInfo.environment["APP_SNAPSHOT_PAGES"]?
        .split(separator: ",").contains { ["stt-scroll", "karaoke-scroll", "workspace-scroll"].contains($0) } == true

    /// Exercise the real, throttled Activity Bar on every seeded page. Some pages fit
    /// entirely in the window. Report those as activity only, never as a scroll pass.
    static func measureWorkspaceScroll(model: AppModel) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }),
              let screen = window.screen else { return print("SNAPSHOT missing workspace-scroll window") }
        print("SNAPSHOT workspace \(Int(window.frame.width))×\(Int(window.frame.height)), \(screen.maximumFramesPerSecond) Hz")
        // `APP_SCROLL_LISTS=flagged-review,sub-compare` measures only these.
        let wanted = ProcessInfo.processInfo.environment["APP_SCROLL_LISTS"].map { $0.split(separator: ",").map(String.init) }
        for page in SidebarItem.allCases where wanted?.contains(page.rawValue) ?? true {
            model.sidebar = page
            let run = model.activity("Sample", page: page, step: "Reviewing lines")
            defer { run.finish() }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let list = views(NSScrollView.self, in: window.contentView)
                .filter { !$0.isHiddenOrHasHiddenAncestor && $0.frame.width > LayoutMetric.sidebarMax
                    && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
                .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            if let list { print("SNAPSHOT list \(page.rawValue) \(list.frame.size) of \(list.documentView?.frame.height ?? 0)") }
            var step: CGFloat = 24
            let frames = await ScrollMeter(list: list, screen: screen, step: 0) { frame in
                run.report(fraction: Double(frame) / 240, eta: 241 - Double(frame))
                guard let list else { return }
                let clip = list.contentView
                var bounds = clip.bounds
                bounds.origin.y += step
                let next = clip.constrainBoundsRect(bounds)
                if next.origin.y != bounds.origin.y { step.negate() }
                clip.scroll(to: next.origin)
                list.reflectScrolledClipView(clip)
            }.run(frames: 240)
            print("SNAPSHOT workspace \(page.rawValue) \(list == nil ? "activity only" : "activity + scroll"): \(frames)")
        }
    }

    /// 21d, release gate only. Exercise both galleries under the live stage. The shorter one needs
    /// fewer frames per pass so that time spent resting at its end doesn't dilute the measurements.
    static func measureKaraokeScroll(model: AppModel) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }),
              let screen = window.screen ?? .main else { return print("SNAPSHOT missing karaoke-scroll window") }
        let gallery = model.subReviewTools.animations.gallery
        model.showInspector = false
        gallery.reset()
        gallery.page = .library
        model.karaokeSound.jump = .animations
        model.sidebar = .karaoke
        guard await wait({ model.karaokeSound.jump == nil }) else { return print("SNAPSHOT missing karaoke-scroll stage") }
        for page in KaraokeGallery.Page.allCases {
            gallery.page = page
            if page == .customize {
                // The library opens the current settings when the picker changes.
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                gallery.effects.selectedTab = .transitions
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let list = views(NSScrollView.self, in: window.contentView)
                .filter({ ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 500 })
                .max(by: { $0.bounds.width < $1.bounds.width }), let document = list.documentView
            else { return print("SNAPSHOT missing karaoke-scroll \(page.rawValue)") }
            let travel = document.frame.height - list.contentView.bounds.height
            for step: CGFloat in [24, -24, 80, -80] {
                let count = min(420, Int(travel / abs(step)))
                let frames = await ScrollMeter(list: list, screen: screen, step: step).run(frames: count)
                print("SNAPSHOT scroll karaoke \(page.rawValue) \(Int(step)) pt/frame: \(frames)")
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
        }
    }

    static func measureSTTScroll(model: AppModel) async {
        // Each result shows at once, so a profile can start at the right pass.
        setvbuf(stdout, nil, _IOLBF, 0)
        let previous = model.selectedJobUID, context = model.container.mainContext
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }), let screen = window.screen ?? .main,
              let sample = await openScrollSample(model: model) else { return print("SNAPSHOT missing stt-scroll") }
        print("SNAPSHOT scroll \(sample.cues.count) lines, \(Int(window.frame.width))×\(Int(window.frame.height)), "
            + "\(screen.maximumFramesPerSecond) Hz")
        // 18o: with frame numbers too, for the two lists that show the most lines. `APP_SCROLL_LISTS=cards,table` measures only these.
        let wanted = ProcessInfo.processInfo.environment["APP_SCROLL_LISTS"].map { $0.split(separator: ",").map(String.init) }
        let tools = model.subReviewTools
        let originalSpeech = tools.showsSpeechOnSigns
        defer { tools.showsSpeechOnSigns = originalSpeech }
        for (layout, name, timing, speech) in [
            (.detailed, "cards", .time, true), (.compact, "table", .time, true), (.classic, "classic", .time, true),
            (.compact, "table frames", .frames, true), (.classic, "classic frames", .frames, true),
            (.detailed, "cards sign speech off", .time, false), (.compact, "table sign speech off", .time, false),
        ] as [(STTCompareViewMode, String, STTCompareTimingDisplay, Bool)] where wanted?.contains(name) ?? true {
            tools.showsSpeechOnSigns = speech
            (model.sttCompareViewMode, model.sttCompareTimingDisplay) = (layout, timing)
            try? await Task.sleep(for: .seconds(1))
            let list = views(RowHandle.HandleView.self, in: window.contentView).lazy.compactMap(\.enclosingScrollView).first
            guard let list else { return print("SNAPSHOT missing stt-scroll-\(name)") }
            // 24 points a frame is a brisk scroll at 120 Hz, and 80 a hard flick. The way back passes rows that were there before.
            // Classic has much shorter rows. Leave travel for both speeds and
            // reverse exactly the distance covered, without idling at the ends.
            let travel = max(0, (list.documentView?.frame.height ?? 0) - list.contentView.bounds.height)
            let brisk = min(420, Int(travel / 2 / 24))
            let flick = min(240, Int((travel - CGFloat(brisk) * 24) / 80))
            guard brisk > 0, flick > 0 else { return print("SNAPSHOT missing stt-scroll travel") }
            for (step, pass) in [(24, "scroll"), (80, "flick"), (-80, "flick back"), (-24, "scroll back")] as [(CGFloat, String)] {
                let frames = await ScrollMeter(list: list, screen: screen, step: step).run(frames: abs(step) > 24 ? flick : brisk)
                print("SNAPSHOT scroll \(name) \(pass): \(frames)")
                try? await Task.sleep(for: .milliseconds(400))
            }
            if name == "classic" { await measureTyping(model: model, window: window, screen: screen) }
        }
        (model.sttCompareViewMode, model.sttCompareTimingDisplay) = (.detailed, .time)
        await model.waitForCacheWrites()
        sample.remove(from: context)
        model.selectedJobUID = previous
    }

    /// 19c: how long the main thread is busy for each letter that is typed in a row of **Classic**.
    private static func measureTyping(model: AppModel, window: NSWindow, screen: NSScreen) async {
        guard let uid = model.sttCompareRows.dropFirst(3).first else { return }
        model.goToCue(uid)
        try? await Task.sleep(for: .milliseconds(600))
        guard let grip = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == uid }),
              let list = grip.enclosingScrollView else { return print("SNAPSHOT missing stt-typing") }
        grip.openForTests()
        guard await wait({ (window.firstResponder as? NSTextView)?.isDescendant(of: list) == true }),
              let editor = window.firstResponder as? NSTextView else { return print("SNAPSHOT missing stt-typing box") }
        // Three letters a second would be quick typing. One in every fourth frame is thirty.
        let frames = await ScrollMeter(list: list, screen: screen, step: 0) { frame in
            if frame % 4 == 0 { editor.insertText("a", replacementRange: NSRange(location: 0, length: 0)) }
        }.run(frames: 240)
        print("SNAPSHOT scroll classic typing: \(frames)")
        window.makeFirstResponder(nil)
        window.undoManager?.undo()
    }

    /// An episode of 460 lines with everything a row can show: real pictures, badges, warnings, misspelled words and transcripts.
    private static func openScrollSample(model: AppModel) async -> ClipSample? {
        guard let ffmpeg = model.dependencies.probes[.ffmpeg]?.executablePath, let clip = await makeTheaterQCClip(ffmpeg: ffmpeg) else { return nil }
        let context = model.container.mainContext
        let preset = ShowPreset(name: "Sample Show", glossaryEntries: [
            ShowGlossaryEntry(term: "Yohko"), ShowGlossaryEntry(term: "Kagariya", category: "Place"),
        ])
        context.insert(preset)
        let job = ExtractionJob(title: "Sample Episode 03", sourcePath: clip.path, status: .completed)
        job.presetUID = preset.uid
        context.insert(job)
        let openings = ["The lantern", "Every ship", "Our captain", "That harbor", "A quiet road", "The old gate", "Someone"]
        let middles = ["is waiting", "was burning", "has already left", "keeps turning", "will never return", "cannot be seen"]
        let endings = ["before the morning bell", "behind the northern hills", "with Yohko and the others", "while Ychko sleeps", "at Kagariya", "on the othr side", "after the storm", "for one more night"]
        let cues = (0..<460).map { place in
            var text = "\(openings[place % 7]) \(middles[place % 6]) \(endings[place % 8])\(place % 9 == 4 ? " , you know.." : ".")"
            if place % 4 == 1 { text += "\nAnd nobody told us  about number \(place)." }
            let start = 200 + place * 20 // The clip is ten seconds long.
            let cue = SubtitleCue(
                jobUID: job.uid, index: place + 1, startMs: start, endMs: start + 18 + place % 5, engineAText: text, engineBText: text,
                editedText: text, sttOriginal: "北の丘の向こうで、\(place)番目の灯りがまだ燃えている。",
                sttRomanized: "Kita no oka no mukou de, \(place)-banme no akari ga mada moete iru.",
                sttEnglish: "Beyond the northern hills, light number \(place) is still burning."
            )
            if place % 5 == 2 { cue.isVerified = true }
            if place % 6 == 3 { cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue }
            if place % 11 == 5 { cue.zoneRaw = "top" }
            if place % 13 == 6 { cue.song = SongTag(section: .op, isKaraoke: place % 2 == 0) }
            if place % 17 == 8 { (cue.isSignMarked, cue.signComment) = (true, "Sign: store plaque") }
            if place % 19 == 9 { cue.cueLocks = [.text] }
            cue.stage2Confidence = [0.98, 0.7, 0.4][place % 3]
            return cue
        }
        cues.forEach(context.insert)
        try? context.save()
        model.sidebar = .sttCompare
        model.sttCompareViewMode = .detailed
        model.selectedJobUID = job.uid
        guard await wait({ model.sttCompareRows.count == cues.count }) else { return nil }
        // The checks of every line are done before the scrolling starts, as when a person opens the page.
        try? await Task.sleep(for: .seconds(4))
        return ClipSample(job: job, cues: cues, folder: clip.deletingLastPathComponent())
    }
}

/// Scrolls a list a little for every frame of the display and adds up how long the main thread works until the next one. That
/// covers everything: new rows, layout, drawing, the commit to the window server and pictures that arrive in between. The CPU time
/// of the main thread leaves out what it waits for, which other apps on a busy Mac decide.
private final class ScrollMeter: NSObject {
    private let list: NSScrollView?
    private let screen: NSScreen
    private let step: CGFloat
    private var link: CADisplayLink?
    private var busy: [Double] = []
    private var cpu: [Double] = []
    private var ticks: [CFTimeInterval] = []
    private var worked = 0.0
    private var woke = CACurrentMediaTime()
    private var cpuStart = 0.0
    private var frames = 0
    private var distance: CGFloat = 0
    private var done: CheckedContinuation<Void, Never>?
    /// Something else to do in each frame.
    private let each: ((Int) -> Void)?

    init(list: NSScrollView?, screen: NSScreen, step: CGFloat, each: ((Int) -> Void)? = nil) {
        (self.list, self.screen, self.step, self.each) = (list, screen, step, each)
    }

    struct Frames: CustomStringConvertible {
        let busy: [Double]
        let cpu: [Double]
        let late: Int
        let distance: CGFloat

        private func percentile(_ part: Double, of times: [Double]) -> Double {
            times.isEmpty ? 0 : times.sorted()[min(times.count - 1, Int((Double(times.count) * part).rounded(.up)) - 1)]
        }

        var description: String {
            let over = busy.count { $0 > 1_000 / 120 }
            return String(
                format: "p50 %.2f ms, p95 %.2f ms, p99 %.2f ms, max %.2f ms, %d of %d frames over 8.33 ms, %d frames late, %.0f pt; "
                    + "CPU p50 %.2f ms, p95 %.2f ms, p99 %.2f ms",
                percentile(0.5, of: busy), percentile(0.95, of: busy), percentile(0.99, of: busy), busy.max() ?? 0, over, busy.count,
                late, distance, percentile(0.5, of: cpu), percentile(0.95, of: cpu), percentile(0.99, of: cpu)
            )
        }
    }

    func run(frames: Int) async -> Frames {
        self.frames = frames
        // The last things a pass of the run loop does and the first thing after its sleep.
        let sleeps = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [unowned self] _, _ in
            MainActor.assumeIsolated { self.worked += CACurrentMediaTime() - self.woke }
        }
        let wakes = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, .min) { [unowned self] _, _ in
            MainActor.assumeIsolated { self.woke = CACurrentMediaTime() }
        }
        for observer in [sleeps, wakes] { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
        let link = screen.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        self.link = link
        await withCheckedContinuation { continuation in
            done = continuation
            link.add(to: .main, forMode: .common)
        }
        for observer in [sleeps, wakes] { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        let period = 1.0 / Double(max(60, screen.maximumFramesPerSecond))
        let late = zip(ticks.dropFirst(), ticks).count { $0 - $1 > period * 1.5 }
        return Frames(busy: busy.map { $0 * 1_000 }, cpu: cpu.map { $0 * 1_000 }, late: late, distance: distance)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), cpuNow = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
        // What came before the first frame is not part of the scrolling.
        if !ticks.isEmpty {
            busy.append(worked + now - woke)
            cpu.append(cpuNow - cpuStart)
        }
        ticks.append(now)
        (worked, woke, cpuStart) = (0, now, cpuNow)
        guard busy.count < frames else {
            link.invalidate()
            self.link = nil
            done?.resume()
            done = nil
            return
        }
        let before = list?.contentView.bounds.minY ?? 0
        defer { distance += abs((list?.contentView.bounds.minY ?? 0) - before) }
        each?(ticks.count)
        guard step != 0, let list else { return }
        let clip = list.contentView
        var bounds = clip.bounds
        bounds.origin.y += step
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        list.reflectScrolledClipView(clip)
    }
}
