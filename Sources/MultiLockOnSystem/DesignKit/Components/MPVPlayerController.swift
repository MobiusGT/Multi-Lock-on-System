import Darwin
import Foundation
import MultiLockOnSystemKit
import Observation
import OpenGL
import os

/// Audio track reported by an active embedded `libmpv` playback session.
nonisolated struct MPVAudioTrack: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let language: String
    let isSelected: Bool

    var displayLabel: String {
        let lang = language.isEmpty ? "und" : language
        if title.isEmpty {
            return "Track \(id) (\(lang))"
        }
        return "Track \(id) — \(title) (\(lang))"
    }
}

/// Manages a single embedded-only `libmpv` playback context (`vo=libmpv`, `hwdec=videotoolbox`)
/// with dynamic IINA / Homebrew `libmpv.2.dylib` loading, A-B Cue Loop, frame-accurate seek,
/// playback speed, audio track switching, live Master `.ass` subtitle preview, and leak-free teardown.
@MainActor
@Observable
final class MPVPlayerController {
    static let speedOptions: [Double] = [0.75, 1.0, 1.25]

    private(set) var probe: MPVLibraryProbeResult = MPVLibraryProbeResult(sourceKind: .missing)
    var videoInfo: ProbedMediaInfo?
    private(set) var loadedVideoURL: URL? = nil {
        didSet { if loadedVideoURL != oldValue { videoInfo = nil } }
    }
    private(set) var isFileLoaded: Bool = false
    private(set) var isPlaying: Bool = false
    private(set) var currentTimeMs: Int = 0
    private(set) var durationMs: Int = 0
    private(set) var playbackSpeed: Double = 1.0
    private(set) var abLoopEnabled: Bool = false
    private(set) var abLoopStartMs: Int? = nil
    private(set) var abLoopEndMs: Int? = nil
    private(set) var audioTracks: [MPVAudioTrack] = []
    private(set) var selectedAudioTrackID: Int = 1
    private(set) var statusNote: String? = nil

    @ObservationIgnored
    let stateBox = MPVNativeStateBox()
    private(set) var renderGeneration: UInt64 = 0

    @ObservationIgnored
    private var liveSubTempURL: URL? = nil

    @ObservationIgnored
    private var hasAttachedLiveSub: Bool = false

    @ObservationIgnored
    private var lastPreference: MPVLibrarySourcePreference = .auto

    @ObservationIgnored
    private var lastCustomPath: String? = nil

    init(
        preference: MPVLibrarySourcePreference = .auto,
        customPath: String? = nil,
        autoInitialize: Bool = false
    ) {
        self.lastPreference = preference
        self.lastCustomPath = customPath
        if autoInitialize {
            reloadEngine(preference: preference, customPath: customPath)
        }
    }

    isolated deinit {
        stateBox.teardownAll()
    }

    /// Loads or reloads `libmpv.2.dylib` according to the user's source preference, preserving
    /// any currently loaded video URL and playhead cleanly.
    func reloadEngine(
        preference: MPVLibrarySourcePreference,
        customPath: String?
    ) {
        let priorVideo = loadedVideoURL
        let priorTimeMs = currentTimeMs
        lastPreference = preference
        lastCustomPath = customPath

        teardown(keepVideoReference: true)

        let (library, result) = MPVDynamicLibrary.loadBestAvailable(
            preference: preference,
            customPath: customPath
        )
        probe = result
        guard let library else {
            statusNote = result.loadError
            return
        }

        guard let ctx = library.create() else {
            probe.loadError = "Could not create embedded libmpv instance."
            statusNote = probe.loadError
            return
        }

        _ = library.setOption(ctx, name: "vo", value: "libmpv")
        _ = library.setOption(ctx, name: "hwdec", value: "videotoolbox")
        _ = library.setOption(ctx, name: "keep-open", value: "yes")
        _ = library.setOption(ctx, name: "sub-auto", value: "no")
        _ = library.setOption(ctx, name: "osd-level", value: "0")
        _ = library.setOption(ctx, name: "input-default-bindings", value: "no")
        _ = library.setOption(ctx, name: "input-vo-keyboard", value: "no")
        _ = library.setOption(ctx, name: "pause", value: "yes")
        _ = library.setOption(ctx, name: "audio-client-name", value: "Multi Lock-on System")

        guard library.initialize(ctx) >= 0 else {
            library.terminateDestroy(ctx)
            probe.loadError = "Could not initialize embedded libmpv instance."
            statusNote = probe.loadError
            return
        }

        _ = library.observe(ctx, name: "time-pos", format: .double, userdata: 1)
        _ = library.observe(ctx, name: "duration", format: .double, userdata: 2)
        _ = library.observe(ctx, name: "pause", format: .flag, userdata: 3)
        _ = library.observe(ctx, name: "speed", format: .double, userdata: 4)
        _ = library.observe(ctx, name: "aid", format: .int64, userdata: 5)
        _ = library.observe(ctx, name: "track-list/count", format: .int64, userdata: 6)

        stateBox.install(library: library, handle: ctx, controller: self, generation: renderGeneration)
        statusNote = nil

        if let priorVideo {
            openVideo(url: priorVideo, initialSeekMs: priorTimeMs)
        }
    }

    /// Configures a display-only probe snapshot (used in `KitGalleryView` for state verification
    /// without opening a live media context).
    func setPreviewState(
        probe: MPVLibraryProbeResult,
        videoTitle: String? = nil,
        currentMs: Int = 72_400,
        durationMs: Int = 1_440_000,
        isPlaying: Bool = false
    ) {
        self.probe = probe
        self.currentTimeMs = currentMs
        self.durationMs = durationMs
        self.isPlaying = isPlaying
        self.loadedVideoURL = videoTitle.map { URL(fileURLWithPath: "/tmp/\($0)") }
        self.isFileLoaded = videoTitle != nil && probe.isAvailable
        self.audioTracks = probe.isAvailable
            ? [
                MPVAudioTrack(id: 1, title: "Japanese Original", language: "jpn", isSelected: true),
                MPVAudioTrack(id: 2, title: "English Dub", language: "eng", isSelected: false),
            ]
            : []
        self.selectedAudioTrackID = 1
    }

    // MARK: - Playback Controls

    func openVideo(url: URL, initialSeekMs: Int? = nil) {
        loadedVideoURL = url
        isFileLoaded = false
        hasAttachedLiveSub = false
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyFlag(ctx, name: "pause", value: true)
        _ = lib.runCommand(ctx, args: ["loadfile", url.path, "replace"])
        if let initialSeekMs, initialSeekMs > 0 {
            let sec = String(format: "%.3f", Double(initialSeekMs) / 1000.0)
            _ = lib.runCommand(ctx, args: ["seek", sec, "absolute+exact"])
            currentTimeMs = initialSeekMs
        } else {
            currentTimeMs = 0
        }
        isPlaying = false
    }

    func seek(toMs ms: Int, exact: Bool = true) {
        let clamped = max(0, ms)
        currentTimeMs = clamped
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        let sec = String(format: "%.3f", Double(clamped) / 1000.0)
        _ = lib.runCommand(ctx, args: ["seek", sec, exact ? "absolute+exact" : "absolute"])
    }

    func play() {
        isPlaying = true
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyFlag(ctx, name: "pause", value: false)
    }

    func pause() {
        isPlaying = false
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyFlag(ctx, name: "pause", value: true)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func setSpeed(_ speed: Double) {
        let clamped = min(max(0.25, speed), 2.5)
        playbackSpeed = clamped
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyDouble(ctx, name: "speed", value: clamped)
    }

    /// Configures or clears an A-B Cue Loop (`startMs - 250ms` to `endMs + 250ms`, clamped >= 0 ms).
    func setABLoop(startMs: Int?, endMs: Int?) {
        guard let startMs, let endMs, endMs > startMs else {
            clearABLoop()
            return
        }
        let aMs = max(0, startMs - 250)
        let bMs = endMs + 250
        abLoopStartMs = aMs
        abLoopEndMs = bMs
        abLoopEnabled = true
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyDouble(ctx, name: "ab-loop-a", value: Double(aMs) / 1000.0)
        _ = lib.setPropertyDouble(ctx, name: "ab-loop-b", value: Double(bMs) / 1000.0)
    }

    func clearABLoop() {
        abLoopEnabled = false
        abLoopStartMs = nil
        abLoopEndMs = nil
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyStr(ctx, name: "ab-loop-a", value: "no")
        _ = lib.setPropertyStr(ctx, name: "ab-loop-b", value: "no")
    }

    func selectAudioTrack(id: Int) {
        selectedAudioTrackID = id
        audioTracks = audioTracks.map {
            MPVAudioTrack(id: $0.id, title: $0.title, language: $0.language, isSelected: $0.id == id)
        }
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        _ = lib.setPropertyStr(ctx, name: "aid", value: "\(id)")
    }

    /// Writes a live temporary `.ass` overlay reflecting the current Master track and hot-reloads it
    /// inside the embedded `libmpv` renderer via `sub-add` / `sub-reload`.
    func updateLiveMasterSubtitles(
        cues: [ExportableSubtitleCue],
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        style: ASSStyleOptions = .default
    ) {
        let assText = ASSExporter.render(
            cues,
            options: SubtitleExportOptions(
                exportSRT: false,
                exportASS: true,
                exportReleaseNotes: false,
                videoWidth: videoWidth,
                videoHeight: videoHeight,
                title: "Sub Compare Live Preview",
                assStyle: style
            )
        )
        let url: URL
        if let existing = liveSubTempURL {
            url = existing
        } else {
            url = FileManager.default.temporaryDirectory
                .appending(path: "mlos-mpv-live-\(UUID().uuidString).ass", directoryHint: .notDirectory)
            liveSubTempURL = url
        }
        stateBox.setTempSubtitleURL(url)
        do {
            try assText.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            statusNote = error.localizedDescription
            return
        }

        guard isFileLoaded, let (lib, ctx) = stateBox.activeClient() else { return }
        if !hasAttachedLiveSub {
            _ = lib.runCommand(ctx, args: ["sub-add", url.path, "select", "Master Preview"])
            hasAttachedLiveSub = true
        } else {
            _ = lib.runCommand(ctx, args: ["sub-reload"])
        }
    }

    func teardown(keepVideoReference: Bool = false) {
        renderGeneration &+= 1
        stateBox.teardownAll(keepSubtitle: keepVideoReference)
        hasAttachedLiveSub = false
        isFileLoaded = false
        isPlaying = false
        if !keepVideoReference {
            probe = MPVLibraryProbeResult(sourceKind: .missing)
            loadedVideoURL = nil
            currentTimeMs = 0
            durationMs = 0
            audioTracks = []
            liveSubTempURL = nil
        }
    }

    fileprivate func fileLoaded(tracks: [MPVAudioTrack], duration: Int) {
        isFileLoaded = true
        durationMs = max(0, duration)
        audioTracks = tracks
        if let active = tracks.first(where: \.isSelected) {
            selectedAudioTrackID = active.id
        }
        if !hasAttachedLiveSub, let url = liveSubTempURL, FileManager.default.fileExists(atPath: url.path),
           let (lib, ctx) = stateBox.activeClient() {
            _ = lib.runCommand(ctx, args: ["sub-add", url.path, "select", "Master Preview"])
            hasAttachedLiveSub = true
        }
    }

    fileprivate func apply(_ change: MPVPropertyChange) {
        switch change {
        case .time(let ms): currentTimeMs = ms
        case .duration(let ms): durationMs = ms
        case .playing(let playing): isPlaying = playing
        case .speed(let speed): playbackSpeed = speed
        case .audioID(let id): selectedAudioTrackID = id
        case .tracks(let tracks): audioTracks = tracks
        }
    }
}

fileprivate nonisolated enum MPVPropertyChange: Sendable {
    case time(Int), duration(Int), playing(Bool), speed(Double), audioID(Int), tracks([MPVAudioTrack])
}

/// The model layer and native renderer share one retain, even if Core Animation
/// releases its reference while the last draw or a teardown is in flight.
nonisolated final class MPVGLContext {
    let raw: CGLContextObj
    let invalidate: @Sendable () -> Void

    init(_ raw: CGLContextObj, invalidate: @escaping @Sendable () -> Void) {
        self.raw = raw
        self.invalidate = invalidate
        _ = CGLRetainContext(raw)
    }

    deinit { CGLReleaseContext(raw) }

    func withCurrent(_ body: () -> Void) {
        CGLLockContext(raw)
        let previous = CGLGetCurrentContext()
        defer {
            CGLSetCurrentContext(previous)
            CGLUnlockContext(raw)
        }
        CGLSetCurrentContext(raw)
        body()
    }
}

/// Only the controller's main-actor teardown can destroy a published handle.
/// Draws use the CGL lock, event reads use eventQueue. Never wait for either
/// while holding the state lock.
nonisolated final class MPVNativeStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private let teardownLock = NSLock()
    private let eventQueue = DispatchQueue(label: "com.mobiusgt.multi-lock-on-system.mpv-events", qos: .userInteractive)
    private var library: MPVDynamicLibrary?
    private var handle: OpaquePointer?
    private var generation: UInt64 = 0
    private var renderer: (context: OpaquePointer, gl: MPVGLContext)?
    private var tempSubtitleURL: URL?
    @MainActor private weak var controller: MPVPlayerController?

    @MainActor
    func install(library: MPVDynamicLibrary, handle: OpaquePointer, controller: MPVPlayerController, generation: UInt64) {
        self.controller = controller
        lock.withLock {
            self.library = library
            self.handle = handle
            self.generation = generation
        }
        setWakeup(library, handle)
    }

    private func setWakeup(_ lib: MPVDynamicLibrary, _ ctx: OpaquePointer) {
        lib.setWakeupCallback(ctx, { opaque in
            guard let opaque else { return }
            let box = Unmanaged<MPVNativeStateBox>.fromOpaque(opaque).takeUnretainedValue()
            box.eventQueue.async { box.drainEventsOnQueue() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private func post(_ generation: UInt64, _ update: @escaping @MainActor @Sendable (MPVPlayerController) -> Void) {
        Task { @MainActor [weak self] in
            guard let controller = self?.controller, controller.renderGeneration == generation else { return }
            update(controller)
        }
    }

    private func drainEventsOnQueue() {
        let generation = lock.withLock { self.generation }
        while let (lib, ctx) = activeClient() {
            guard let evtRaw = lib.waitEvent(ctx, 0) else { break }
            let evt = evtRaw.assumingMemoryBound(to: MPVEventC.self).pointee
            let id = MPVEventID(rawValue: evt.event_id) ?? .none
            if id == .none { break }

            switch id {
            case .shutdown:
                return
            case .fileLoaded:
                let tracks = Self.readAudioTracks(lib: lib, ctx: ctx)
                let dur = Int(((lib.readPropertyDouble(ctx, name: "duration") ?? 0) * 1000.0).rounded())
                post(generation) { $0.fileLoaded(tracks: tracks, duration: dur) }
            case .propertyChange:
                guard let propPtr = evt.data?.assumingMemoryBound(to: MPVEventPropertyC.self) else { continue }
                let prop = propPtr.pointee
                guard let namePtr = prop.name else { continue }
                let name = String(cString: namePtr)
                let fmt = MPVFormat(rawValue: prop.format) ?? .none

                if name == "time-pos", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let ms = max(0, Int((dPtr.pointee * 1000.0).rounded()))
                    post(generation) { $0.apply(.time(ms)) }
                } else if name == "duration", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let ms = max(0, Int((dPtr.pointee * 1000.0).rounded()))
                    post(generation) { $0.apply(.duration(ms)) }
                } else if name == "pause", fmt == .flag, let fPtr = prop.data?.assumingMemoryBound(to: Int32.self) {
                    let playing = (fPtr.pointee == 0)
                    post(generation) { $0.apply(.playing(playing)) }
                } else if name == "speed", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let spd = dPtr.pointee
                    post(generation) { $0.apply(.speed(spd)) }
                } else if name == "aid", fmt == .int64, let iPtr = prop.data?.assumingMemoryBound(to: Int64.self) {
                    let aid = Int(iPtr.pointee)
                    post(generation) { $0.apply(.audioID(aid)) }
                } else if name == "track-list/count" {
                    let tracks = Self.readAudioTracks(lib: lib, ctx: ctx)
                    post(generation) { $0.apply(.tracks(tracks)) }
                }
            default:
                break
            }
        }
    }

    private nonisolated static func readAudioTracks(lib: MPVDynamicLibrary, ctx: OpaquePointer) -> [MPVAudioTrack] {
        let count = Int(lib.readPropertyInt64(ctx, name: "track-list/count") ?? 0)
        guard count > 0 else { return [] }
        var result: [MPVAudioTrack] = []
        for idx in 0..<count {
            guard lib.readPropertyString(ctx, name: "track-list/\(idx)/type") == "audio" else { continue }
            let id = Int(lib.readPropertyInt64(ctx, name: "track-list/\(idx)/id") ?? Int64(idx + 1))
            let title = lib.readPropertyString(ctx, name: "track-list/\(idx)/title") ?? ""
            let lang = lib.readPropertyString(ctx, name: "track-list/\(idx)/lang") ?? ""
            let selected = lib.readPropertyFlag(ctx, name: "track-list/\(idx)/selected") ?? false
            result.append(MPVAudioTrack(id: id, title: title, language: lang, isSelected: selected))
        }
        return result
    }

    func setTempSubtitleURL(_ url: URL?) {
        lock.lock()
        tempSubtitleURL = url
        lock.unlock()
    }

    func activeClient() -> (MPVDynamicLibrary, OpaquePointer)? {
        lock.lock()
        defer { lock.unlock() }
        guard let lib = library, let handle else { return nil }
        return (lib, handle)
    }

    /// Called with the layer's CGL context locked and current.
    func attachRenderContext(gl: MPVGLContext, generation: UInt64, getProcAddress: MPVGetProcAddressFn) -> Bool {
        // A different surface may have removed the old renderer but may
        // still be freeing it. Never wait for teardown while holding CGL.
        guard teardownLock.try() else {
            gl.invalidate()
            return false
        }
        defer { teardownLock.unlock() }
        lock.lock()
        defer { lock.unlock() }
        guard self.generation == generation, let lib = library, let handle else { return false }
        if let renderer { return renderer.gl === gl }

        var apiTypeCString = Array("opengl".utf8CString)
        var glInit = MPVOpenGLInitParamsC(get_proc_address: getProcAddress, get_proc_address_ctx: nil)
        var renderCtx: OpaquePointer? = nil

        let status: Int32 = apiTypeCString.withUnsafeMutableBufferPointer { apiBuf in
            withUnsafeMutablePointer(to: &glInit) { glPtr in
                var params: [MPVRenderParamC] = [
                    MPVRenderParamC(type: .apiType, data: UnsafeMutableRawPointer(apiBuf.baseAddress)),
                    MPVRenderParamC(type: .openGLInitParams, data: UnsafeMutableRawPointer(glPtr)),
                    MPVRenderParamC(type: .invalid, data: nil),
                ]
                return params.withUnsafeMutableBufferPointer { pBuf in
                    lib.renderContextCreate(&renderCtx, handle, UnsafeMutableRawPointer(pBuf.baseAddress))
                }
            }
        }

        guard status >= 0, let created = renderCtx else {
            return false
        }

        renderer = (created, gl)
        lib.renderContextSetUpdateCallback(created, { ctx in
            guard let ctx else { return }
            Unmanaged<MPVGLContext>.fromOpaque(ctx).takeUnretainedValue().invalidate()
        }, Unmanaged.passUnretained(gl).toOpaque())
        return true
    }

    /// Detach removes the renderer under lock, then waits for this draw's CGL lock.
    func renderFrame(gl: MPVGLContext, fbo: Int32, width: Int32, height: Int32) {
        let (lib, current) = lock.withLock { (library, renderer) }
        guard let lib, let current, current.gl === gl, width > 0, height > 0 else { return }
        let rctx = current.context
        _ = lib.renderContextUpdate(rctx)

        var fboStruct = MPVOpenGLFBOC(fbo: fbo, w: width, h: height, internalFormat: 0)
        var flipY: Int32 = 1
        var blockTarget: Int32 = 0

        withUnsafeMutablePointer(to: &fboStruct) { fboPtr in
            withUnsafeMutablePointer(to: &flipY) { flipPtr in
                withUnsafeMutablePointer(to: &blockTarget) { blockPtr in
                    var params: [MPVRenderParamC] = [
                        MPVRenderParamC(type: .openGLFBO, data: UnsafeMutableRawPointer(fboPtr)),
                        MPVRenderParamC(type: .flipY, data: UnsafeMutableRawPointer(flipPtr)),
                        MPVRenderParamC(type: .blockForTargetTime, data: UnsafeMutableRawPointer(blockPtr)),
                        MPVRenderParamC(type: .invalid, data: nil),
                    ]
                    params.withUnsafeMutableBufferPointer { pBuf in
                        _ = lib.renderContextRender(rctx, UnsafeMutableRawPointer(pBuf.baseAddress))
                    }
                }
            }
        }
        lib.renderContextReportSwap(rctx)
    }

    func detachRenderContext(gl: MPVGLContext) {
        teardownLock.withLock { freeRenderer(matching: gl) }
    }

    private func freeRenderer(matching gl: MPVGLContext? = nil) {
        lock.lock()
        guard let lib = library, let current = renderer, gl == nil || current.gl === gl else {
            lock.unlock()
            return
        }
        renderer = nil
        lock.unlock()
        current.gl.withCurrent {
            lib.renderContextSetUpdateCallback(current.context, nil, nil)
            lib.renderContextFree(current.context)
        }
    }

    @MainActor
    func teardownAll(keepSubtitle: Bool = false) {
        teardownLock.lock()
        defer { teardownLock.unlock() }
        lock.lock()
        let lib = library
        let oldHandle = handle
        handle = nil
        let subURL = keepSubtitle ? nil : tempSubtitleURL
        if !keepSubtitle { tempSubtitleURL = nil }
        lock.unlock()

        if let lib, let oldHandle {
            lib.setWakeupCallback(oldHandle, nil, nil)
            freeRenderer()
            eventQueue.sync { lib.terminateDestroy(oldHandle) }
        }
        lock.withLock { library = nil }
        if let subURL { try? FileManager.default.removeItem(at: subURL) }
    }
}
