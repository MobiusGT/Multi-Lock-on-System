import Foundation

/// External CLI tools probed on startup and managed under Settings > Dependencies.
public enum DependencyTool: String, CaseIterable, Identifiable, Codable, Sendable {
    case uv
    case ffmpeg
    case ffprobe
    case mkvmerge

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .uv: "uv"
        case .ffmpeg: "ffmpeg"
        case .ffprobe: "ffprobe"
        case .mkvmerge: "mkvtoolnix (mkvmerge)"
        }
    }

    public var binaryName: String { rawValue }

    public var isOptional: Bool {
        self == .mkvmerge
    }

    public var versionArguments: [String] {
        switch self {
        case .uv, .mkvmerge: ["--version"]
        case .ffmpeg, .ffprobe: ["-version"]
        }
    }
}

/// How an external dependency binary was installed or configured.
public enum DependencyInstallSource: String, Codable, Equatable, Sendable {
    case custom = "Custom"
    case homebrew = "Homebrew"
    case standalone = "Standalone"
    case appManaged = "App-Managed"
    case missing = "Not Installed"
}

/// Probe result for a single dependency binary.
public struct DependencyProbeResult: Equatable, Codable, Sendable {
    public var tool: DependencyTool
    public var executablePath: String?
    public var version: String?
    public var source: DependencyInstallSource

    public var isInstalled: Bool {
        executablePath != nil && source != .missing
    }

    public init(
        tool: DependencyTool,
        executablePath: String?,
        version: String? = nil,
        source: DependencyInstallSource
    ) {
        self.tool = tool
        self.executablePath = executablePath
        self.version = version
        self.source = source
    }
}

/// Deterministic Apple Silicon environment inputs for dependency path probing (injectable for unit tests).
public struct DependencySearchEnvironment: Sendable {
    public var homeDirectory: String
    public var appManagedBinDirectory: String
    public var pathEntries: [String]
    public var homebrewBinDirectories: [String]

    public init(
        homeDirectory: String = NSHomeDirectory(),
        appManagedBinDirectory: String = AppConstants.managedBinDirectory().path,
        pathEntries: [String] = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init),
        homebrewBinDirectories: [String] = ["/opt/homebrew/bin"]
    ) {
        self.homeDirectory = homeDirectory
        self.appManagedBinDirectory = appManagedBinDirectory
        self.pathEntries = pathEntries
        self.homebrewBinDirectories = homebrewBinDirectories
    }

    /// Ordered Apple Silicon search directories:
    /// 1. /opt/homebrew/bin (Apple Silicon Homebrew)
    /// 2. ~/.local/bin (standalone installs)
    /// 3. /usr/local/bin (manual installs). Apps opened from Finder do not have it on PATH.
    /// 4. Remaining PATH entries (preserving order, deduplicated)
    /// 5. ~/Library/Application Support/Multi Lock-on System/bin (App-Managed)
    public var orderedSearchDirectories: [String] {
        let localBin = URL(fileURLWithPath: homeDirectory)
            .appending(path: ".local/bin")
            .path
        let raw = homebrewBinDirectories + [localBin, "/usr/local/bin"] + pathEntries + [appManagedBinDirectory]

        var seen = Set<String>()
        var result: [String] = []
        for dir in raw {
            let normalized = Self.normalizeDirectory(dir)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    static func normalizeDirectory(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: trimmed).standardizedFileURL.path
    }
}

/// Deterministic binary path resolver and source classifier.
public enum DependencyResolver: Sendable {
    public static func resolve(
        tool: DependencyTool,
        customOverridePath: String? = nil,
        environment: DependencySearchEnvironment = DependencySearchEnvironment(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        resolveSymlink: (String) -> String = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    ) -> DependencyProbeResult {
        if let custom = customOverridePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            if isExecutable(expanded) {
                return DependencyProbeResult(tool: tool, executablePath: expanded, source: .custom)
            }
        }

        let managedBin = DependencySearchEnvironment.normalizeDirectory(environment.appManagedBinDirectory)
        for directory in environment.orderedSearchDirectories {
            let candidate = URL(fileURLWithPath: directory)
                .appending(path: tool.binaryName)
                .path
            if isExecutable(candidate) {
                let source = classifySource(
                    executablePath: candidate,
                    resolvedPath: resolveSymlink(candidate),
                    managedBinDirectory: managedBin,
                    homeDirectory: environment.homeDirectory
                )
                return DependencyProbeResult(tool: tool, executablePath: candidate, source: source)
            }
        }

        return DependencyProbeResult(tool: tool, executablePath: nil, source: .missing)
    }

    public static func classifySource(
        executablePath: String,
        resolvedPath: String,
        managedBinDirectory: String,
        homeDirectory: String
    ) -> DependencyInstallSource {
        let normalizedExec = DependencySearchEnvironment.normalizeDirectory(executablePath)
        let normalizedResolved = DependencySearchEnvironment.normalizeDirectory(resolvedPath)
        let normalizedManaged = DependencySearchEnvironment.normalizeDirectory(managedBinDirectory)
        let normalizedLocalBin = DependencySearchEnvironment.normalizeDirectory(
            URL(fileURLWithPath: homeDirectory).appending(path: ".local/bin").path
        )

        if normalizedExec.hasPrefix(normalizedManaged + "/") || normalizedResolved.hasPrefix(normalizedManaged + "/") {
            return .appManaged
        }

        if normalizedExec.hasPrefix("/opt/homebrew/")
            || normalizedResolved.hasPrefix("/opt/homebrew/")
            || normalizedResolved.contains("/Cellar/")
            || normalizedResolved.contains("/Homebrew/")
        {
            return .homebrew
        }

        if normalizedExec.hasPrefix(normalizedLocalBin + "/") {
            return .standalone
        }

        return .standalone
    }

    /// Detects whether Apple Silicon Homebrew (`/opt/homebrew/bin/brew`) is installed.
    public static func resolveHomebrewPath(
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        let candidate = "/opt/homebrew/bin/brew"
        return isExecutable(candidate) ? candidate : nil
    }
}

/// Parses clean human-readable version numbers from CLI tool output.
public enum DependencyVersionParser: Sendable {
    public static func parse(tool: DependencyTool, output: String) -> String? {
        let firstLine = output
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty else { return nil }

        switch tool {
        case .uv:
            // Example: "uv 0.6.14 (a1b2c3d 2026-03-01)"
            let parts = firstLine.split(separator: " ")
            if parts.count >= 2, parts[0].lowercased() == "uv" {
                return String(parts[1])
            }
            return firstLine

        case .ffmpeg, .ffprobe:
            // Example: "ffmpeg version 7.1.1 Copyright (c) 2000-2024 the FFmpeg developers"
            let parts = firstLine.split(separator: " ")
            if let idx = parts.firstIndex(where: { $0.lowercased() == "version" }),
               parts.index(after: idx) < parts.endIndex {
                return String(parts[parts.index(after: idx)])
            }
            return firstLine

        case .mkvmerge:
            // Example: "mkvmerge v89.0 ('And the Day Goes On') 64-bit"
            let parts = firstLine.split(separator: " ")
            if parts.count >= 2, parts[0].lowercased() == "mkvmerge" {
                return String(parts[1])
            }
            return firstLine
        }
    }
}

/// Computes workspace readiness banner text for the active Pipeline Preset.
public struct ReadinessSummary: Equatable, Sendable {
    public var presetName: String
    public var missingItems: [String]

    public var isReady: Bool { missingItems.isEmpty }

    public var bannerTitle: String {
        "Missing tools for \(presetName): \(missingItems.joined(separator: ", "))"
    }

    public init(presetName: String, missingItems: [String]) {
        self.presetName = presetName
        self.missingItems = missingItems
    }

    public static func evaluate(
        presetName: String,
        requiredTools: [DependencyTool],
        probes: [DependencyTool: DependencyProbeResult],
        missingExtras: [String] = []
    ) -> ReadinessSummary {
        var missing: [String] = []
        for tool in requiredTools {
            if probes[tool]?.isInstalled != true {
                missing.append(tool.displayName)
            }
        }
        for extra in missingExtras where !missing.contains(extra) {
            missing.append(extra)
        }
        return ReadinessSummary(presetName: presetName, missingItems: missing)
    }
}
