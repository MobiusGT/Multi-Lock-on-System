import Darwin
import Foundation
import MultiLockOnSystemKit
import Observation
import os

/// Audio track reported by an active embedded `libmpv` playback session.
struct MPVAudioTrack: Identifiable, Equatable, Sendable {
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
    private(set) var loadedVideoURL: URL? = nil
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
    private let stateBox = MPVNativeStateBox()

    @ObservationIgnored
    private let eventQueue = DispatchQueue(label: "com.mobiusgt.multi-lock-on-system.mpv-events", qos: .userInteractive)

    @ObservationIgnored
    private var liveSubTempURL: URL? = nil

    @ObservationIgnored
    private var hasAttachedLiveSub: Bool = false

    @ObservationIgnored
    private var lastPreference: MPVLibrarySourcePreference = .auto

    @ObservationIgnored
    private var lastCustomPath: String? = nil

    @ObservationIgnored
    private var renderUpdateHandler: (() -> Void)? = nil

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

    deinit {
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

        stateBox.install(library: library, handle: ctx)
        installWakeupCallback()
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
            stateBox.setTempSubtitleURL(url)
        }
        try? assText.write(to: url, atomically: true, encoding: .utf8)

        guard isFileLoaded, let (lib, ctx) = stateBox.activeClient() else { return }
        if !hasAttachedLiveSub {
            _ = lib.runCommand(ctx, args: ["sub-add", url.path, "select", "Master Preview"])
            hasAttachedLiveSub = true
        } else {
            _ = lib.runCommand(ctx, args: ["sub-reload"])
        }
    }

    // MARK: - OpenGL Render Context Bridge

    nonisolated func attachRenderContext(
        getProcAddress: MPVGetProcAddressFn,
        onNeedsRender: @escaping @Sendable () -> Void
    ) -> Bool {
        stateBox.attachRenderContext(getProcAddress: getProcAddress, onNeedsRender: onNeedsRender)
    }

    nonisolated func renderFrame(fbo: Int32, width: Int32, height: Int32) {
        stateBox.renderFrame(fbo: fbo, width: width, height: height)
    }

    nonisolated func detachRenderContext() {
        stateBox.detachRenderContext()
    }

    func teardown(keepVideoReference: Bool = false) {
        stateBox.teardownAll()
        hasAttachedLiveSub = false
        isFileLoaded = false
        isPlaying = false
        if !keepVideoReference {
            loadedVideoURL = nil
            currentTimeMs = 0
            durationMs = 0
            audioTracks = []
            if let url = liveSubTempURL {
                try? FileManager.default.removeItem(at: url)
                liveSubTempURL = nil
            }
        }
    }

    // MARK: - Wakeup Event Pump

    private func installWakeupCallback() {
        guard let (lib, ctx) = stateBox.activeClient() else { return }
        let unmanagedSelf = Unmanaged.passUnretained(self).toOpaque()
        lib.setWakeupCallback(ctx, { userCtx in
            guard let userCtx else { return }
            let controller = Unmanaged<MPVPlayerController>.fromOpaque(userCtx).takeUnretainedValue()
            controller.scheduleDrainEvents()
        }, unmanagedSelf)
    }

    private nonisolated func scheduleDrainEvents() {
        eventQueue.async { [weak self] in
            self?.drainEventsOnQueue()
        }
    }

    private nonisolated func drainEventsOnQueue() {
        while let (lib, ctx) = stateBox.activeClient() {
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
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isFileLoaded = true
                    self.durationMs = max(0, dur)
                    self.audioTracks = tracks
                    if let active = tracks.first(where: \.isSelected) {
                        self.selectedAudioTrackID = active.id
                    }
                    if let liveURL = self.liveSubTempURL,
                       FileManager.default.fileExists(atPath: liveURL.path),
                       let (activeLib, activeCtx) = self.stateBox.activeClient()
                    {
                        _ = activeLib.runCommand(activeCtx, args: ["sub-add", liveURL.path, "select", "Master Preview"])
                        self.hasAttachedLiveSub = true
                    }
                }
            case .propertyChange:
                guard let propPtr = evt.data?.assumingMemoryBound(to: MPVEventPropertyC.self) else { continue }
                let prop = propPtr.pointee
                guard let namePtr = prop.name else { continue }
                let name = String(cString: namePtr)
                let fmt = MPVFormat(rawValue: prop.format) ?? .none

                if name == "time-pos", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let ms = max(0, Int((dPtr.pointee * 1000.0).rounded()))
                    Task { @MainActor [weak self] in
                        self?.currentTimeMs = ms
                    }
                } else if name == "duration", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let ms = max(0, Int((dPtr.pointee * 1000.0).rounded()))
                    Task { @MainActor [weak self] in
                        self?.durationMs = ms
                    }
                } else if name == "pause", fmt == .flag, let fPtr = prop.data?.assumingMemoryBound(to: Int32.self) {
                    let playing = (fPtr.pointee == 0)
                    Task { @MainActor [weak self] in
                        self?.isPlaying = playing
                    }
                } else if name == "speed", fmt == .double, let dPtr = prop.data?.assumingMemoryBound(to: Double.self) {
                    let spd = dPtr.pointee
                    Task { @MainActor [weak self] in
                        self?.playbackSpeed = spd
                    }
                } else if name == "aid", fmt == .int64, let iPtr = prop.data?.assumingMemoryBound(to: Int64.self) {
                    let aid = Int(iPtr.pointee)
                    Task { @MainActor [weak self] in
                        self?.selectedAudioTrackID = aid
                    }
                } else if name == "track-list/count" {
                    let tracks = Self.readAudioTracks(lib: lib, ctx: ctx)
                    Task { @MainActor [weak self] in
                        self?.audioTracks = tracks
                    }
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
}

/// Thread-safe holder coordinating the C `mpv_handle` and `mpv_render_context` so GL/mpv teardown
/// strictly frees `renderContext` BEFORE `mpv_terminate_destroy` with zero dangling callbacks.
private nonisolated final class MPVNativeStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var library: MPVDynamicLibrary? = nil
    private var handle: OpaquePointer? = nil
    private var renderContext: OpaquePointer? = nil
    private var onNeedsRender: (@Sendable () -> Void)? = nil
    private var tempSubtitleURL: URL? = nil

    func setTempSubtitleURL(_ url: URL?) {
        lock.lock()
        tempSubtitleURL = url
        lock.unlock()
    }

    func install(library: MPVDynamicLibrary, handle: OpaquePointer) {
        lock.lock()
        self.library = library
        self.handle = handle
        lock.unlock()
    }

    func activeClient() -> (MPVDynamicLibrary, OpaquePointer)? {
        lock.lock()
        defer { lock.unlock() }
        guard let lib = library, let handle else { return nil }
        return (lib, handle)
    }

    func attachRenderContext(
        getProcAddress: MPVGetProcAddressFn,
        onNeedsRender: @escaping @Sendable () -> Void
    ) -> Bool {
        guard let (lib, handle) = activeClient() else { return false }
        detachRenderContext()

        var apiTypeCString = Array("opengl".utf8CString)
        var glInit = MPVOpenGLInitParamsC(get_proc_address: getProcAddress, get_proc_address_ctx: nil)
        var advControl: Int32 = 1
        var renderCtx: OpaquePointer? = nil

        let status: Int32 = apiTypeCString.withUnsafeMutableBufferPointer { apiBuf in
            withUnsafeMutablePointer(to: &glInit) { glPtr in
                withUnsafeMutablePointer(to: &advControl) { advPtr in
                    var params: [MPVRenderParamC] = [
                        MPVRenderParamC(type: .apiType, data: UnsafeMutableRawPointer(apiBuf.baseAddress)),
                        MPVRenderParamC(type: .openGLInitParams, data: UnsafeMutableRawPointer(glPtr)),
                        MPVRenderParamC(type: .advancedControl, data: UnsafeMutableRawPointer(advPtr)),
                        MPVRenderParamC(type: .invalid, data: nil),
                    ]
                    return params.withUnsafeMutableBufferPointer { pBuf in
                        lib.renderContextCreate(&renderCtx, handle, UnsafeMutableRawPointer(pBuf.baseAddress))
                    }
                }
            }
        }

        guard status >= 0, let created = renderCtx else {
            return false
        }

        lock.lock()
        self.renderContext = created
        self.onNeedsRender = onNeedsRender
        lock.unlock()

        let boxPtr = Unmanaged.passUnretained(self).toOpaque()
        lib.renderContextSetUpdateCallback(created, { ctx in
            guard let ctx else { return }
            let box = Unmanaged<MPVNativeStateBox>.fromOpaque(ctx).takeUnretainedValue()
            box.notifyNeedsRender()
        }, boxPtr)
        return true
    }

    func renderFrame(fbo: Int32, width: Int32, height: Int32) {
        lock.lock()
        let lib = library
        let rctx = renderContext
        lock.unlock()

        guard let lib, let rctx, width > 0, height > 0 else { return }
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

    func detachRenderContext() {
        lock.lock()
        let lib = library
        let rctx = renderContext
        renderContext = nil
        onNeedsRender = nil
        lock.unlock()

        if let lib, let rctx {
            lib.renderContextSetUpdateCallback(rctx, nil, nil)
            lib.renderContextFree(rctx)
        }
    }

    func teardownAll() {
        detachRenderContext()
        lock.lock()
        let lib = library
        let oldHandle = handle
        let subURL = tempSubtitleURL
        library = nil
        handle = nil
        tempSubtitleURL = nil
        lock.unlock()

        if let lib, let oldHandle {
            lib.setWakeupCallback(oldHandle, nil, nil)
            lib.terminateDestroy(oldHandle)
        }
        if let subURL {
            try? FileManager.default.removeItem(at: subURL)
        }
    }

    private func notifyNeedsRender() {
        lock.lock()
        let cb = onNeedsRender
        lock.unlock()
        cb?()
    }
}
