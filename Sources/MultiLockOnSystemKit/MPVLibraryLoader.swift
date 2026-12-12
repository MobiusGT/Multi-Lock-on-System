import Darwin
import Foundation
import os
import Security

// MARK: - Player Library Preference & Probe Model

/// User preference selecting which external `libmpv.2.dylib` powers the embedded video player.
public enum MPVLibrarySourcePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "auto"
    case homebrew = "homebrew"
    case iina = "iina"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto (IINA → Homebrew mpv)"
        case .homebrew: "Homebrew mpv"
        case .iina: "IINA"
        case .custom: "Custom Path"
        }
    }
}

/// Concrete source resolved for `libmpv.2.dylib`.
public enum MPVResolvedSourceKind: String, Equatable, Codable, Sendable {
    case iina = "IINA"
    case homebrew = "Homebrew mpv"
    case custom = "Custom"
    case missing = "Not Installed"
}

/// Candidate `libmpv.2.dylib` path in resolution priority order.
public struct MPVLibraryCandidate: Equatable, Sendable {
    public var sourceKind: MPVResolvedSourceKind
    public var path: String

    public init(sourceKind: MPVResolvedSourceKind, path: String) {
        self.sourceKind = sourceKind
        self.path = path
    }
}

/// Result of probing available `libmpv.2.dylib` installations and optional Homebrew update status.
public struct MPVLibraryProbeResult: Equatable, Codable, Sendable {
    public var sourceKind: MPVResolvedSourceKind
    public var dylibPath: String?
    public var hostAppVersion: String?
    public var runtimeVersion: String?
    public var outdatedLatestVersion: String?
    public var loadError: String?

    public var isAvailable: Bool {
        dylibPath != nil && sourceKind != .missing && loadError == nil
    }

    public var isHomebrewOutdated: Bool {
        outdatedLatestVersion != nil
    }

    public var displayTitle: String {
        switch sourceKind {
        case .iina:
            if let v = hostAppVersion, !v.isEmpty {
                return "IINA v\(v)"
            }
            return "IINA"
        case .homebrew:
            if let v = hostAppVersion, !v.isEmpty {
                return "Homebrew mpv v\(v)"
            }
            return "Homebrew mpv"
        case .custom:
            return "Custom libmpv"
        case .missing:
            return "Not Installed"
        }
    }

    public var compactBadgeTitle: String {
        switch sourceKind {
        case .iina: "IINA libmpv"
        case .homebrew: "Homebrew mpv"
        case .custom: "Custom libmpv"
        case .missing: "Install mpv"
        }
    }

    public init(
        sourceKind: MPVResolvedSourceKind,
        dylibPath: String? = nil,
        hostAppVersion: String? = nil,
        runtimeVersion: String? = nil,
        outdatedLatestVersion: String? = nil,
        loadError: String? = nil
    ) {
        self.sourceKind = sourceKind
        self.dylibPath = dylibPath
        self.hostAppVersion = hostAppVersion
        self.runtimeVersion = runtimeVersion
        self.outdatedLatestVersion = outdatedLatestVersion
        self.loadError = loadError
    }
}

/// Pure, testable resolver for external `libmpv.2.dylib` installations on Apple Silicon macOS 26+.
public enum MPVLibraryResolver: Sendable {
    public static let iinaDylibPath = "/Applications/IINA.app/Contents/Frameworks/libmpv.2.dylib"
    public static let iinaInfoPlistPath = "/Applications/IINA.app/Contents/Info.plist"
    public static let homebrewDylibPath = "/opt/homebrew/lib/libmpv.2.dylib"
    public static let homebrewOptDylibPath = "/opt/homebrew/opt/mpv/lib/libmpv.2.dylib"

    /// Returns ordered `libmpv.2.dylib` candidates according to the user's source preference.
    public static func candidates(
        for preference: MPVLibrarySourcePreference,
        customPath: String? = nil
    ) -> [MPVLibraryCandidate] {
        var list: [MPVLibraryCandidate] = []
        let trimmedCustom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch preference {
        case .auto:
            list.append(MPVLibraryCandidate(sourceKind: .iina, path: iinaDylibPath))
            list.append(MPVLibraryCandidate(sourceKind: .homebrew, path: homebrewDylibPath))
            list.append(MPVLibraryCandidate(sourceKind: .homebrew, path: homebrewOptDylibPath))
        case .homebrew:
            list.append(MPVLibraryCandidate(sourceKind: .homebrew, path: homebrewDylibPath))
            list.append(MPVLibraryCandidate(sourceKind: .homebrew, path: homebrewOptDylibPath))
        case .iina:
            list.append(MPVLibraryCandidate(sourceKind: .iina, path: iinaDylibPath))
        case .custom:
            if let custom = trimmedCustom, !custom.isEmpty {
                let expanded = (custom as NSString).expandingTildeInPath
                list.append(MPVLibraryCandidate(sourceKind: .custom, path: expanded))
            }
        }
        return list
    }

    /// Resolves the active `libmpv.2.dylib` candidate without performing `dlopen` (fast, deterministic).
    public static func resolve(
        preference: MPVLibrarySourcePreference = .auto,
        customPath: String? = nil,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        readIINAVersion: () -> String? = { readBundleShortVersion(plistPath: iinaInfoPlistPath) },
        readHomebrewMPVVersion: () -> String? = { readHomebrewCellarVersion() }
    ) -> MPVLibraryProbeResult {
        for candidate in candidates(for: preference, customPath: customPath) {
            if fileExists(candidate.path) {
                let hostVer: String? = switch candidate.sourceKind {
                case .iina: readIINAVersion()
                case .homebrew: readHomebrewMPVVersion()
                case .custom, .missing: nil
                }
                return MPVLibraryProbeResult(
                    sourceKind: candidate.sourceKind,
                    dylibPath: candidate.path,
                    hostAppVersion: hostVer
                )
            }
        }
        return MPVLibraryProbeResult(sourceKind: .missing)
    }

    /// Reads `CFBundleShortVersionString` from an app's `Info.plist` (e.g., `/Applications/IINA.app/Contents/Info.plist`).
    public static func readBundleShortVersion(plistPath: String = iinaInfoPlistPath) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = dict["CFBundleShortVersionString"] as? String
        else { return nil }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Reads Homebrew `mpv` version from its Cellar symlink (e.g., `/opt/homebrew/Cellar/mpv/0.40.0/...`) without spawning a process.
    public static func readHomebrewCellarVersion(
        optDirPath: String = "/opt/homebrew/opt/mpv"
    ) -> String? {
        let resolved = URL(fileURLWithPath: optDirPath).resolvingSymlinksInPath().path
        guard resolved.contains("/Cellar/mpv/") else { return nil }
        let parts = resolved.components(separatedBy: "/Cellar/mpv/")
        guard parts.count == 2 else { return nil }
        let version = parts[1].split(separator: "/").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (version?.isEmpty == false) ? version : nil
    }

    /// Parses `brew outdated --verbose mpv` output, e.g. `mpv (0.39.0) < 0.40.0`.
    public static func parseBrewOutdatedMPV(output: String) -> (installed: String?, available: String)? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line == "mpv" {
                return (nil, "update available")
            }
            guard line.hasPrefix("mpv ") || line.hasPrefix("mpv(") else { continue }
            // Format: "mpv (0.39.0_1) < 0.40.0" or "mpv (0.39.0) != 0.40.0"
            let installed: String?
            if let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close {
                installed = String(line[line.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            } else {
                installed = nil
            }
            for sep in ["<", "!="] {
                if let range = line.range(of: sep) {
                    let rhs = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !rhs.isEmpty {
                        return (installed, rhs)
                    }
                }
            }
            return (installed, "update available")
        }
        return nil
    }

    /// Formats `mpv_client_api_version()` packed `(major << 16) | minor` into a readable string.
    public static func formatClientAPIVersion(_ packed: UInt64) -> String {
        let major = (packed >> 16) & 0xFFFF
        let minor = packed & 0xFFFF
        return "API \(major).\(minor)"
    }
}

// MARK: - C ABI Definitions for libmpv 2.x

public enum MPVFormat: Int32, Sendable {
    case none = 0
    case string = 1
    case osdString = 2
    case flag = 3
    case int64 = 4
    case double = 5
}

public enum MPVEventID: Int32, Sendable {
    case none = 0
    case shutdown = 1
    case logMessage = 2
    case getPropertyReply = 3
    case setPropertyReply = 4
    case commandReply = 5
    case startFile = 6
    case endFile = 7
    case fileLoaded = 8
    case seek = 20
    case playbackRestart = 21
    case propertyChange = 22
}

public struct MPVEventC {
    public var event_id: Int32
    public var error: Int32
    public var reply_userdata: UInt64
    public var data: UnsafeMutableRawPointer?
}

public struct MPVEventPropertyC {
    public var name: UnsafePointer<CChar>?
    public var format: Int32
    public var data: UnsafeMutableRawPointer?
}

public enum MPVRenderParamType: Int32, Sendable {
    case invalid = 0
    case apiType = 1
    case openGLInitParams = 2
    case openGLFBO = 3
    case flipY = 4
    case advancedControl = 10
    case blockForTargetTime = 12
    case skipRendering = 13
}

public struct MPVRenderParamC {
    public var type: Int32
    public var data: UnsafeMutableRawPointer?

    public init(type: MPVRenderParamType, data: UnsafeMutableRawPointer? = nil) {
        self.type = type.rawValue
        self.data = data
    }
}

public typealias MPVGetProcAddressFn = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?
public typealias MPVWakeupCallbackFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
public typealias MPVRenderUpdateCallbackFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

public struct MPVOpenGLInitParamsC {
    public var get_proc_address: MPVGetProcAddressFn?
    public var get_proc_address_ctx: UnsafeMutableRawPointer?

    public init(
        get_proc_address: MPVGetProcAddressFn?,
        get_proc_address_ctx: UnsafeMutableRawPointer? = nil
    ) {
        self.get_proc_address = get_proc_address
        self.get_proc_address_ctx = get_proc_address_ctx
    }
}

public struct MPVOpenGLFBOC {
    public var fbo: Int32
    public var w: Int32
    public var h: Int32
    public var internal_format: Int32

    public init(fbo: Int32, w: Int32, h: Int32, internalFormat: Int32 = 0) {
        self.fbo = fbo
        self.w = w
        self.h = h
        self.internal_format = internalFormat
    }
}

public enum MPVLibraryError: Error, LocalizedError, Sendable {
    case notInstalled
    case openFailed(String)
    case missingSymbol(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "Neither IINA nor Homebrew mpv is installed. Install mpv via Homebrew or install IINA to enable embedded playback."
        case .openFailed:
            "Could not load the external libmpv player engine. Reinstall or update mpv in Settings > Dependencies."
        case .missingSymbol(let sym):
            "The loaded libmpv library is incompatible (missing \(sym)). Update mpv or switch library source in Settings > Dependencies."
        }
    }
}

/// Validate the resolved image, including Homebrew's Cellar symlink target.
/// Admin group write permission on /Applications and /opt/homebrew is normal.
public enum MPVLibraryPathValidator {
    public static func validate(_ path: String) throws -> String {
        let refused = MPVLibraryError.openFailed("Invalid libmpv image")
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw refused }
        guard let resolved = realpath(path, nil) else { throw MPVLibraryError.notInstalled }
        defer { Darwin.free(resolved) }
        guard let canonical = String(validatingCString: resolved) else { throw refused }
        let url = URL(fileURLWithPath: canonical)
        guard url.lastPathComponent.hasPrefix("libmpv"), url.lastPathComponent.hasSuffix(".dylib") else {
            throw refused
        }

        var current = canonical
        while true {
            var info = stat()
            let expected = current == canonical ? S_IFREG : S_IFDIR
            guard lstat(current, &info) == 0, (info.st_mode & S_IFMT) == expected,
                  info.st_uid == 0 || info.st_uid == getuid(), (info.st_mode & S_IWOTH) == 0 else {
                throw refused
            }
            if current == "/" { break }
            current = (current as NSString).deletingLastPathComponent
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try hasArm64Dylib(file) else { throw refused }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else { throw refused }
        // Do not switch to a different inode between inspection and dlopen.
        var opened = stat()
        var latest = stat()
        guard fstat(file.fileDescriptor, &opened) == 0, lstat(canonical, &latest) == 0,
              opened.st_dev == latest.st_dev, opened.st_ino == latest.st_ino else { throw refused }
        return canonical
    }

    private static func hasArm64Dylib(_ file: FileHandle) throws -> Bool {
        // Check the actual little-endian mach_header_64, even for a fat binary.
        func thin(_ header: Data) -> Bool {
            header.count >= 32 && header.prefix(8).elementsEqual([0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1])
                && header[12..<16].elementsEqual([6, 0, 0, 0]) // MH_DYLIB
        }
        guard let header = try file.read(upToCount: 32), header.count == 32 else { return false }
        if thin(header) { return true }
        let magic = Array(header.prefix(4))
        let wide = magic == [0xca, 0xfe, 0xba, 0xbf]
        guard wide || magic == [0xca, 0xfe, 0xba, 0xbe] else { return false }
        let count = header[4..<8].reduce(0) { ($0 << 8) | Int($1) }
        guard (1...64).contains(count) else { return false }
        try file.seek(toOffset: 8)
        let stride = wide ? 32 : 20
        for _ in 0..<count {
            guard let arch = try file.read(upToCount: stride), arch.count == stride else { return false }
            guard arch.prefix(4).elementsEqual([1, 0, 0, 12]) else { continue }
            let offset = arch[8..<(wide ? 16 : 12)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard offset <= UInt64(Int64.max) else { return false }
            try file.seek(toOffset: offset)
            return thin(try file.read(upToCount: 32) ?? Data())
        }
        return false
    }
}

/// Dynamic `dlopen`/`dlsym` C-ABI loader for `libmpv.2.dylib`.
/// Reuses IINA's bundled `libmpv.2.dylib` or Homebrew's `libmpv.2.dylib` without static linking
/// and without ever launching an external player window.
/// The dlopen handle and resolved C function table remain immutable until deinit.
/// Runtime version discovery is the only shared mutation and uses an unfair lock.
/// Player handles and render contexts have separate synchronization in the client.
public final class MPVDynamicLibrary: @unchecked Sendable {
    public typealias CreateFn = @convention(c) () -> OpaquePointer?
    public typealias InitializeFn = @convention(c) (OpaquePointer?) -> Int32
    public typealias TerminateDestroyFn = @convention(c) (OpaquePointer?) -> Void
    public typealias ClientAPIVersionFn = @convention(c) () -> UInt64
    public typealias SetOptionStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    public typealias CommandFn = @convention(c) (OpaquePointer?, UnsafePointer<UnsafePointer<CChar>?>?) -> Int32
    public typealias CommandAsyncFn = @convention(c) (OpaquePointer?, UInt64, UnsafePointer<UnsafePointer<CChar>?>?) -> Int32
    public typealias CommandStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Int32
    public typealias SetPropertyFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    public typealias SetPropertyStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    public typealias GetPropertyFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    public typealias GetPropertyStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    public typealias FreeFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
    public typealias ObservePropertyFn = @convention(c) (OpaquePointer?, UInt64, UnsafePointer<CChar>?, Int32) -> Int32
    public typealias SetWakeupCallbackFn = @convention(c) (OpaquePointer?, MPVWakeupCallbackFn?, UnsafeMutableRawPointer?) -> Void
    public typealias WaitEventFn = @convention(c) (OpaquePointer?, Double) -> UnsafeRawPointer?
    public typealias RenderContextCreateFn = @convention(c) (UnsafeMutablePointer<OpaquePointer?>?, OpaquePointer?, UnsafeMutableRawPointer?) -> Int32
    public typealias RenderContextSetUpdateCallbackFn = @convention(c) (OpaquePointer?, MPVRenderUpdateCallbackFn?, UnsafeMutableRawPointer?) -> Void
    public typealias RenderContextUpdateFn = @convention(c) (OpaquePointer?) -> UInt64
    public typealias RenderContextRenderFn = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Int32
    public typealias RenderContextReportSwapFn = @convention(c) (OpaquePointer?) -> Void
    public typealias RenderContextFreeFn = @convention(c) (OpaquePointer?) -> Void

    public let path: String
    private let handle: UnsafeMutableRawPointer

    public let create: CreateFn
    public let initialize: InitializeFn
    public let terminateDestroy: TerminateDestroyFn
    public let clientAPIVersion: ClientAPIVersionFn
    public let setOptionString: SetOptionStringFn
    public let command: CommandFn
    public let commandAsync: CommandAsyncFn
    public let commandString: CommandStringFn
    public let setProperty: SetPropertyFn
    public let setPropertyString: SetPropertyStringFn
    public let getProperty: GetPropertyFn
    public let getPropertyString: GetPropertyStringFn
    public let free: FreeFn
    public let observeProperty: ObservePropertyFn
    public let setWakeupCallback: SetWakeupCallbackFn
    public let waitEvent: WaitEventFn
    public let renderContextCreate: RenderContextCreateFn
    public let renderContextSetUpdateCallback: RenderContextSetUpdateCallbackFn
    public let renderContextUpdate: RenderContextUpdateFn
    public let renderContextRender: RenderContextRenderFn
    public let renderContextReportSwap: RenderContextReportSwapFn
    public let renderContextFree: RenderContextFreeFn

    private static let logger = Logger(subsystem: "com.mobiusgt.multi-lock-on-system", category: "libmpv")
    private let runtimeVersion = OSAllocatedUnfairLock<String?>(initialState: nil)
    private static let cacheLock = OSAllocatedUnfairLock<[String: MPVDynamicLibrary]>(initialState: [:])

    /// Opens (or reuses cached) `libmpv.2.dylib` at `path` via `dlopen(..., RTLD_NOW | RTLD_LOCAL)`.
    public static func open(at path: String) throws -> MPVDynamicLibrary {
        let canonical = try MPVLibraryPathValidator.validate(path)
        if let existing = cacheLock.withLock({ $0[canonical] }) { return existing }
        guard let rawHandle = dlopen(canonical, RTLD_NOW | RTLD_LOCAL) else {
            let detail = dlerror().map { String(cString: $0) } ?? "dlopen returned nil"
            logger.error("dlopen: \(detail, privacy: .private)")
            throw MPVLibraryError.openFailed("dlopen failed")
        }
        do {
            let loaded = try MPVDynamicLibrary(path: canonical, handle: rawHandle)
            return cacheLock.withLock { cache in
                if let existing = cache[canonical] { return existing }
                cache[canonical] = loaded
                return loaded
            }
        } catch {
            dlclose(rawHandle)
            throw error
        }
    }

    deinit { dlclose(handle) }

    /// Resolves and opens the first loadable candidate for `preference`, returning both the loaded library
    /// and a populated `MPVLibraryProbeResult` with live runtime version string.
    public static func loadBestAvailable(
        preference: MPVLibrarySourcePreference = .auto,
        customPath: String? = nil
    ) -> (library: MPVDynamicLibrary?, probe: MPVLibraryProbeResult) {
        let candidates = MPVLibraryResolver.candidates(for: preference, customPath: customPath)
        var lastError: String? = nil

        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            do {
                let lib = try open(at: candidate.path)
                let apiVer = MPVLibraryResolver.formatClientAPIVersion(lib.clientAPIVersion())
                let hostVer: String? = switch candidate.sourceKind {
                case .iina: MPVLibraryResolver.readBundleShortVersion()
                case .homebrew: MPVLibraryResolver.readHomebrewCellarVersion()
                case .custom, .missing: nil
                }
                let runtimeStr = lib.readRuntimeVersionString() ?? apiVer
                let probe = MPVLibraryProbeResult(
                    sourceKind: candidate.sourceKind,
                    dylibPath: candidate.path,
                    hostAppVersion: hostVer,
                    runtimeVersion: runtimeStr
                )
                return (lib, probe)
            } catch let err as MPVLibraryError {
                lastError = err.localizedDescription
            } catch {
                lastError = MPVLibraryError.openFailed(error.localizedDescription).localizedDescription
            }
        }

        let missingProbe = MPVLibraryProbeResult(
            sourceKind: .missing,
            loadError: lastError
        )
        return (nil, missingProbe)
    }

    private init(path: String, handle: UnsafeMutableRawPointer) throws {
        self.path = path
        self.handle = handle

        func sym<T>(_ name: String) throws -> T {
            guard let ptr = dlsym(handle, name) else {
                if let error = dlerror() {
                    let detail = String(cString: error)
                    MPVDynamicLibrary.logger.error("dlsym: \(detail, privacy: .private)")
                }
                throw MPVLibraryError.missingSymbol(name)
            }
            return unsafeBitCast(ptr, to: T.self)
        }

        self.create = try sym("mpv_create")
        self.initialize = try sym("mpv_initialize")
        self.terminateDestroy = try sym("mpv_terminate_destroy")
        self.clientAPIVersion = try sym("mpv_client_api_version")
        self.setOptionString = try sym("mpv_set_option_string")
        self.command = try sym("mpv_command")
        self.commandAsync = try sym("mpv_command_async")
        self.commandString = try sym("mpv_command_string")
        self.setProperty = try sym("mpv_set_property")
        self.setPropertyString = try sym("mpv_set_property_string")
        self.getProperty = try sym("mpv_get_property")
        self.getPropertyString = try sym("mpv_get_property_string")
        self.free = try sym("mpv_free")
        self.observeProperty = try sym("mpv_observe_property")
        self.setWakeupCallback = try sym("mpv_set_wakeup_callback")
        self.waitEvent = try sym("mpv_wait_event")
        self.renderContextCreate = try sym("mpv_render_context_create")
        self.renderContextSetUpdateCallback = try sym("mpv_render_context_set_update_callback")
        self.renderContextUpdate = try sym("mpv_render_context_update")
        self.renderContextRender = try sym("mpv_render_context_render")
        self.renderContextReportSwap = try sym("mpv_render_context_report_swap")
        self.renderContextFree = try sym("mpv_render_context_free")
    }

    // MARK: - Ergonomic Swift Helpers

    public func readRuntimeVersionString() -> String? {
        runtimeVersion.withLock { cached in
            if let cached { return cached }
            let version = probeRuntimeVersion() ?? MPVLibraryResolver.formatClientAPIVersion(clientAPIVersion())
            cached = version
            return version
        }
    }

    private func probeRuntimeVersion() -> String? {
        guard let ctx = create() else { return nil }
        defer { terminateDestroy(ctx) }
        _ = setOption(ctx, name: "vo", value: "null")
        _ = setOption(ctx, name: "ao", value: "null")
        guard initialize(ctx) >= 0 else {
            return MPVLibraryResolver.formatClientAPIVersion(clientAPIVersion())
        }
        if let raw = readPropertyString(ctx, name: "mpv-version"), !raw.isEmpty {
            return raw
        }
        return MPVLibraryResolver.formatClientAPIVersion(clientAPIVersion())
    }

    @discardableResult
    public func setOption(_ ctx: OpaquePointer, name: String, value: String) -> Int32 {
        name.withCString { nPtr in
            value.withCString { vPtr in
                setOptionString(ctx, nPtr, vPtr)
            }
        }
    }

    @discardableResult
    public func setPropertyStr(_ ctx: OpaquePointer, name: String, value: String) -> Int32 {
        name.withCString { nPtr in
            value.withCString { vPtr in
                setPropertyString(ctx, nPtr, vPtr)
            }
        }
    }

    @discardableResult
    public func setPropertyFlag(_ ctx: OpaquePointer, name: String, value: Bool) -> Int32 {
        var flag: Int32 = value ? 1 : 0
        return name.withCString { nPtr in
            withUnsafeMutablePointer(to: &flag) { ptr in
                setProperty(ctx, nPtr, MPVFormat.flag.rawValue, UnsafeMutableRawPointer(ptr))
            }
        }
    }

    @discardableResult
    public func setPropertyDouble(_ ctx: OpaquePointer, name: String, value: Double) -> Int32 {
        var dbl = value
        return name.withCString { nPtr in
            withUnsafeMutablePointer(to: &dbl) { ptr in
                setProperty(ctx, nPtr, MPVFormat.double.rawValue, UnsafeMutableRawPointer(ptr))
            }
        }
    }

    public func readPropertyString(_ ctx: OpaquePointer, name: String) -> String? {
        let raw = name.withCString { getPropertyString(ctx, $0) }
        guard let raw else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    public func readPropertyDouble(_ ctx: OpaquePointer, name: String) -> Double? {
        var value: Double = 0
        let status = name.withCString { nPtr in
            withUnsafeMutablePointer(to: &value) { ptr in
                getProperty(ctx, nPtr, MPVFormat.double.rawValue, UnsafeMutableRawPointer(ptr))
            }
        }
        return status >= 0 ? value : nil
    }

    public func readPropertyInt64(_ ctx: OpaquePointer, name: String) -> Int64? {
        var value: Int64 = 0
        let status = name.withCString { nPtr in
            withUnsafeMutablePointer(to: &value) { ptr in
                getProperty(ctx, nPtr, MPVFormat.int64.rawValue, UnsafeMutableRawPointer(ptr))
            }
        }
        return status >= 0 ? value : nil
    }

    public func readPropertyFlag(_ ctx: OpaquePointer, name: String) -> Bool? {
        var value: Int32 = 0
        let status = name.withCString { nPtr in
            withUnsafeMutablePointer(to: &value) { ptr in
                getProperty(ctx, nPtr, MPVFormat.flag.rawValue, UnsafeMutableRawPointer(ptr))
            }
        }
        return status >= 0 ? (value != 0) : nil
    }

    @discardableResult
    public func runCommand(_ ctx: OpaquePointer, args: [String], async: Bool = true, replyUserdata: UInt64 = 0) -> Int32 {
        var cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings {
                if let ptr { Darwin.free(ptr) }
            }
        }
        let constPtrs: [UnsafePointer<CChar>?] = cStrings.map { $0.map { UnsafePointer($0) } }
        return constPtrs.withUnsafeBufferPointer { buf in
            if async {
                return commandAsync(ctx, replyUserdata, buf.baseAddress)
            }
            return command(ctx, buf.baseAddress)
        }
    }

    @discardableResult
    public func observe(_ ctx: OpaquePointer, name: String, format: MPVFormat, userdata: UInt64 = 0) -> Int32 {
        name.withCString { observeProperty(ctx, userdata, $0, format.rawValue) }
    }
}
