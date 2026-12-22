import AppKit
import CoreGraphics
import CoreText
import Foundation
import MultiLockOnSystemKit
import os
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@MainActor
struct CueStillTests {
    /// Paints every still in a color derived from its timestamp, so a wrong image is visible in the pixels.
    /// Later cues finish first, which exposes results that land on the wrong row.
    private static let paintedDecoder: CueStillLoader.Decoder = { descriptor, _, _ in
        try? await Task.sleep(for: .milliseconds(max(0, 40 - descriptor.timestampMs / 500)))
        return solidImage(gray: gray(for: descriptor.timestampMs))
    }

    private nonisolated static func gray(for timestampMs: Int) -> CGFloat {
        CGFloat(timestampMs / 1000 % 24) / 24
    }

    private nonisolated static func solidImage(gray: CGFloat) -> CGImage? {
        let context = CGContext(
            data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        return context?.makeImage()
    }

    private func level(_ image: CGImage) throws -> Int {
        let sample = try #require(SourcePreFlightService.extractGrayscaleLuma(from: image, targetWidth: 2, targetHeight: 2))
        return Int(sample.luma[0])
    }

    private func makeModel() throws -> (AppModel, [SubtitleCue]) {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let root = FileManager.default.temporaryDirectory.appending(path: "stills-\(UUID())")
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        model.cueStills = CueStillLoader(decode: Self.paintedDecoder)
        let job = ExtractionJob(title: "Episode", sourcePath: "/tmp/episode.mkv")
        container.mainContext.insert(job)
        // Every cue names the same crop file, as after a re-index. The still must not depend on it.
        var cues: [SubtitleCue] = []
        for index in 0..<12 {
            let start = index * 2000
            let cue = SubtitleCue(
                jobUID: job.uid, index: index + 1, startMs: start, endMs: start + 1500,
                engineAText: "Line", engineBText: "", editedText: "Line", cropFilename: "cue_0001.png"
            )
            container.mainContext.insert(cue)
            cues.append(cue)
        }
        try container.mainContext.save()
        return (model, cues)
    }

    @Test("Each STT Compare row shows the same still that opens on click, also after filtering and reordering")
    func rowMatchesClickedStill() async throws {
        let (model, cues) = try makeModel()
        #expect(Set(cues.map { model.stillDescriptor(for: $0).cacheKey }).count == cues.count)

        for order in [cues, cues.reversed(), cues.filter { $0.index.isMultiple(of: 3) }] {
            // Load all rows at once, as a scroll does.
            let rows = order.map { cue in
                let descriptor = model.stillDescriptor(for: cue)
                return Task { await model.loadStillCrop(for: descriptor) }
            }
            for (cue, row) in zip(order, rows) {
                let rowImage = try #require(await row.value)
                let clicked = try #require(await model.loadFullFrame(for: cue))
                #expect(try level(rowImage) == level(clicked), "Cue \(cue.index)")
                #expect(rowImage.width < clicked.width || rowImage.height < clicked.height)
            }
        }
    }

    @Test("Moving a cue changes its key, and the row follows the clicked still")
    func retimedCueLoadsAgain() async throws {
        let (model, cues) = try makeModel()
        let cue = cues[2]
        let before = model.stillDescriptor(for: cue)
        cue.startMs += 10_000
        cue.endMs += 10_000
        let after = model.stillDescriptor(for: cue)
        #expect(before != after && before.cacheKey != after.cacheKey)
        let row = try #require(await model.loadStillCrop(for: after))
        let clicked = try #require(await model.loadFullFrame(for: cue))
        #expect(try level(row) == level(clicked))
    }

    @Test("Cancelled rows free their decode slot and return nothing")
    func cancelledRowsDoNotBlock() async throws {
        let (model, cues) = try makeModel()
        let rows = cues.map { cue in
            let descriptor = model.stillDescriptor(for: cue)
            return Task { await model.loadStillCrop(for: descriptor) }
        }
        rows.dropLast().forEach { $0.cancel() }
        for row in rows.dropLast() { #expect(await row.value == nil) }
        #expect(await rows[rows.count - 1].value != nil)
    }
}

@MainActor
struct CaptureZoneSamplerTests {
    private nonisolated static func frame(_ lines: [(text: String, midY: Double)]) -> CGImage {
        let size = CGSize(width: 1280, height: 720)
        let context = CGContext(
            data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0.15, green: 0.25, blue: 0.4, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for line in lines {
            let text = NSAttributedString(string: line.text, attributes: [
                .font: CTFontCreateWithName("Helvetica-Bold" as CFString, 44, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            ])
            let ctLine = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(ctLine, .useOpticalBounds)
            context.textPosition = CGPoint(x: (size.width - bounds.width) / 2, y: size.height * (1 - line.midY) - 16)
            CTLineDraw(ctLine, context)
        }
        return context.makeImage()!
    }

    /// Adapts a function that returns one frame to the stream the sampler reads.
    private nonisolated static func source(
        _ capture: @escaping @Sendable (Double) async throws -> CGImage
    ) -> CaptureZoneSampler.FrameSource {
        { times in
            let next = OSAllocatedUnfairLock(initialState: times.makeIterator())
            return AsyncThrowingStream(unfolding: {
                guard let time = next.withLock({ $0.next() }) else { return nil }
                return try await capture(time)
            })
        }
    }

    @Test("Sampling reads recurring dialogue from real frames, skips blank frames and survives bad ones")
    func detectsFromFrames() async throws {
        let black = CGContext(
            data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!.makeImage()!
        #expect(CaptureZoneSampler.isBlank(black))
        let progress = OSAllocatedUnfairLock(initialState: [Int]())
        let times = CaptureZoneScanMode.light.sampleTimes(duration: 400, frameRate: 24)
        let result = try await CaptureZoneSampler.detect(times: times, exclusionMasks: [], frames: Self.source { seconds in
            switch seconds {
            case ..<50: return black
            case ..<80: throw URLError(.cannotDecodeContentData)
            case ..<200: return Self.frame([("The store room is empty", 0.90)])
            case ..<300: return Self.frame([("We looked everywhere for it", 0.84), ("but nobody was there", 0.90)])
            default: return Self.frame([])
            }
        }, onProgress: { finished, _ in progress.withLock { $0.append(finished) } })
        // The plain background frames are flat, so they count as blank as well.
        let zone = try #require(result.bottomZone)
        #expect(result.topZone == nil)
        #expect(result.sampledFrameCount == 22 && result.bottomFrameCount == 22)
        #expect(zone.y < 0.81 && zone.maxY > 0.92)
        #expect(progress.withLock { $0.sorted() } == Array(1...40), "Every sample is reported once")
    }

    @Test("A video without readable frames reports an error after a few tries")
    func failsWithoutReadableFrames() async throws {
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        await #expect(throws: CaptureZoneSamplerError.self) {
            try await CaptureZoneSampler.detect(
                times: CaptureZoneScanMode.standard.sampleTimes(duration: 1_440, frameRate: 24), exclusionMasks: [],
                frames: Self.source { _ in
                    attempts.withLock { $0 += 1 }
                    throw URLError(.fileDoesNotExist)
                }, onProgress: { _, _ in }
            )
        }
        #expect(attempts.withLock { $0 } <= 20)
    }

    @Test("Cancelling a scan stops every worker before its next frame", arguments: CaptureZoneScanMode.allCases)
    func cancels(mode: CaptureZoneScanMode) async throws {
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let task = Task {
            try await CaptureZoneSampler.detect(
                times: mode.sampleTimes(duration: 1_440, frameRate: 24), exclusionMasks: [],
                frames: Self.source { _ in
                    attempts.withLock { $0 += 1 }
                    try? await Task.sleep(for: .seconds(60))
                    return Self.frame([("Hello there", 0.9)])
                }, onProgress: { _, _ in Issue.record("No frame may finish") }
            )
        }
        while attempts.withLock({ $0 }) < 4 { try await Task.sleep(for: .milliseconds(2)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(attempts.withLock { $0 } == 4, "One frame per worker")
    }

    @Test("Detected zones apply together, undo in one step and keep bands without recurring text")
    func appliesAtomically() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(container: container, audioOutputEnabled: false)
        let preset = ShowPreset(name: "Test")
        container.mainContext.insert(preset)
        try container.mainContext.save()
        let original = (preset.bottomZone, preset.topZone, preset.hasTopZone)
        let undo = UndoManager()
        undo.groupsByEvent = false

        let bottom = MultiLockOnSystemKit.NormalizedRect(x: 0.05, y: 0.8, width: 0.9, height: 0.15)
        let top = MultiLockOnSystemKit.NormalizedRect(x: 0.2, y: 0.03, width: 0.6, height: 0.12)
        undo.beginUndoGrouping()
        model.applyDetectedZones(
            CaptureZoneDetection(bottomZone: bottom, topZone: top, bottomFrameCount: 9, topFrameCount: 3, sampledFrameCount: 10),
            for: preset.uid, undoManager: undo
        )
        undo.endUndoGrouping()
        #expect(preset.bottomZone == bottom && preset.topZone == top && preset.hasTopZone)
        undo.undo()
        #expect(preset.bottomZone == original.0 && preset.topZone == original.1 && preset.hasTopZone == original.2)
        undo.redo()
        #expect(preset.bottomZone == bottom && preset.hasTopZone)

        // Nothing found: nothing changes, and an enabled Top Zone stays on.
        model.applyDetectedZones(CaptureZoneDetection(sampledFrameCount: 10), for: preset.uid, undoManager: nil)
        #expect(preset.bottomZone == bottom && preset.hasTopZone)
    }
}

/// Drives the real overlay with mouse events in an off-screen window.
@MainActor
struct VideoCropOverlayPointerTests {
    typealias Zone = MultiLockOnSystemKit.NormalizedRect

    @MainActor @Observable
    final class Zones {
        var bottom = Zone.defaultBottomZone
        var top = Zone.defaultTopZone
        @ObservationIgnored var selection = OverlayRegionSelection.topZone { didSet { selectionRevision += 1 } }
        var selectionRevision = 0
        var bottomCommits: [Zone] = []
        var topCommits: [Zone] = []
    }

    private struct Host: View {
        let zones: Zones
        var body: some View {
            VideoCropOverlay(
                bottomZone: zones.bottom, hasTopZone: true, topZone: zones.top, exclusionMasks: [],
                codedWidth: 1920, codedHeight: 1080,
                selection: Binding(get: { _ = zones.selectionRevision; return zones.selection }, set: { zones.selection = $0 }),
                onCommitBottomZone: { zones.bottom = $0; zones.bottomCommits.append($0) },
                onCommitTopZone: { zones.top = $0; zones.topCommits.append($0) },
                onCommitExclusionMask: { _, _ in }, onToggleTopZone: {}, onAddExclusionMask: {},
                onRemoveExclusionMask: { _ in }
            )
            .frame(width: 800, height: 450)
        }
    }

    /// Points use the overlay's top-left origin.
    private func drag(_ window: NSWindow, from start: CGPoint, by delta: CGSize, steps: Int = 20) async throws {
        func send(_ type: NSEvent.EventType, _ progress: Double) async throws {
            let point = CGPoint(x: start.x + delta.width * progress, y: 450 - (start.y + delta.height * progress))
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(4))
        }
        try await send(.leftMouseDown, 0)
        for step in 1...steps { try await send(.leftMouseDragged, Double(step) / Double(steps)) }
        try await send(.leftMouseUp, 1)
        try await Task.sleep(for: .milliseconds(30))
    }

    @Test("With the Top Zone on, the Bottom Zone moves and resizes, and each drag saves once")
    func bottomZoneStaysInteractive() async throws {
        let zones = Zones()
        let window = NSWindow(
            contentRect: CGRect(x: -5000, y: -5000, width: 800, height: 450), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(zones: zones))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))

        // Move the Bottom Zone while the Top Zone is selected.
        let start = zones.bottom
        try await drag(window, from: CGPoint(x: 400, y: 387), by: CGSize(width: 0, height: -45))
        #expect(zones.selection == .bottomZone)
        #expect(zones.bottomCommits.count == 1 && zones.topCommits.isEmpty)
        #expect(abs(zones.bottom.y - (start.y - 0.1)) < 0.002)
        #expect(abs(zones.bottom.height - start.height) < 1e-6)

        // Resize from its top-left corner. The opposite corner must not drift.
        let moved = zones.bottom
        let corner = CGPoint(x: moved.x * 800, y: moved.y * 450)
        try await drag(window, from: corner, by: CGSize(width: 80, height: -45))
        #expect(zones.bottomCommits.count == 2 && zones.topCommits.isEmpty)
        #expect(abs(zones.bottom.x - (moved.x + 0.1)) < 0.002)
        #expect(abs(zones.bottom.y - (moved.y - 0.1)) < 0.002)
        #expect(abs(zones.bottom.maxX - moved.maxX) < 1e-6 && abs(zones.bottom.maxY - moved.maxY) < 1e-6)

        // The Top Zone still works, and a plain click selects without saving.
        try await drag(window, from: CGPoint(x: 400, y: 45), by: CGSize(width: 40, height: 0))
        #expect(zones.topCommits.count == 1 && zones.selection == .topZone)
        try await drag(window, from: CGPoint(x: zones.bottom.x * 800 + 100, y: zones.bottom.maxY * 450 - 20), by: .zero, steps: 1)
        #expect(zones.selection == .bottomZone && zones.bottomCommits.count == 2)
    }
}
