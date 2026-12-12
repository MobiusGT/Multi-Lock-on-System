import Foundation

/// Action requested for an external CLI dependency.
public enum DependencyAction: String, Equatable, Sendable {
    case install
    case update
    case reinstall

    public var buttonTitle: String {
        switch self {
        case .install: "Install"
        case .update: "Update"
        case .reinstall: "Reinstall"
        }
    }
}

/// Concrete shell/binary command plan built deterministically for testing and execution.
public struct DependencyCommandPlan: Equatable, Sendable {
    public var summary: String
    public var executable: String
    public var arguments: [String]
    public var environmentOverrides: [String: String]

    public var displayCommand: String {
        ([executable] + arguments).joined(separator: " ")
    }

    public init(
        summary: String,
        executable: String,
        arguments: [String],
        environmentOverrides: [String: String] = [:]
    ) {
        self.summary = summary
        self.executable = executable
        self.arguments = arguments
        self.environmentOverrides = environmentOverrides
    }
}

/// Pure command builder for installing, updating, or reinstalling uv and ffmpeg/ffprobe.
public enum DependencyCommandBuilder: Sendable {
    public static let staticFFmpegArm64URL = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffmpeg-darwin-arm64"
    public static let staticFFprobeArm64URL = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffprobe-darwin-arm64"
    public static let uvStandaloneInstallURL = "https://github.com/astral-sh/uv/releases/download/0.13.12/uv-aarch64-apple-darwin.tar.gz"

    private static func verifiedInstaller(bin: String, downloads: String) -> String {
        """
        set -euo pipefail
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        bin=\(shellQuote(bin))
        mkdir -p "$bin"
        tmp=$(mktemp -d "$bin/.install.XXXXXXXX")
        trap 'rm -rf "$tmp"' EXIT
        cd "$tmp"
        fetch() {
            curl -q --proto '=https' --proto-redir '=https' --tlsv1.2 --max-filesize 150000000 --max-time 180 -fsSL "$1" -o "$2"
            echo "$3  $2" | shasum -a 256 -c -
        }
        deploy() {
            [[ -f "$1" && ! -L "$1" && ! -d "$bin/$1" && ! -L "$bin/$1" ]]
            chmod 755 "$1"
            codesign --force -s - "$1"
            codesign --verify --strict "$1"
            mv -f "$1" "$bin/$1"
        }
        \(downloads)
        """
    }

    public static func plan(
        for tool: DependencyTool,
        action: DependencyAction,
        probe: DependencyProbeResult,
        homebrewPath: String?,
        managedBinDirectory: String = AppConstants.managedBinDirectory().path
    ) -> DependencyCommandPlan {
        switch tool {
        case .uv:
            return planUV(
                action: action,
                probe: probe,
                homebrewPath: homebrewPath,
                managedBinDirectory: managedBinDirectory
            )
        case .ffmpeg, .ffprobe:
            return planFFmpegSuite(
                tool: tool,
                action: action,
                probe: probe,
                homebrewPath: homebrewPath,
                managedBinDirectory: managedBinDirectory
            )
        case .mkvmerge:
            return planMKVToolNix(
                action: action,
                probe: probe,
                homebrewPath: homebrewPath
            )
        }
    }

    private static func planUV(
        action: DependencyAction,
        probe: DependencyProbeResult,
        homebrewPath: String?,
        managedBinDirectory: String
    ) -> DependencyCommandPlan {
        if let brew = homebrewPath, !brew.isEmpty {
            let command = probe.source != .homebrew || action == .install ? "install"
                : (action == .reinstall ? "reinstall" : "upgrade")
            return DependencyCommandPlan(summary: "\(action.buttonTitle) uv via Homebrew",
                                         executable: brew, arguments: [command, "uv"])
        }
        let script = verifiedInstaller(bin: managedBinDirectory, downloads: """
        fetch \(shellQuote(uvStandaloneInstallURL)) uv.tar.gz d905e1a64548255c3ed1235fc933e5f7d0d5b7351d2b458c715d47577fe1412c
        tar -xzf uv.tar.gz --strip-components 1 uv-aarch64-apple-darwin/uv
        deploy uv
        """)
        return DependencyCommandPlan(
            summary: "\(action.buttonTitle) standalone uv into App-Managed bin",
            executable: "/bin/zsh",
            arguments: ["-f", "-c", script]
        )
    }

    private static func planFFmpegSuite(
        tool: DependencyTool,
        action: DependencyAction,
        probe: DependencyProbeResult,
        homebrewPath: String?,
        managedBinDirectory: String
    ) -> DependencyCommandPlan {
        // When Homebrew is present, install/upgrade/reinstall the ffmpeg formula (provides both ffmpeg & ffprobe).
        if let brew = homebrewPath, !brew.isEmpty {
            let subcommand: String
            switch action {
            case .install:
                subcommand = "install"
            case .update:
                subcommand = probe.source == .homebrew ? "upgrade" : "install"
            case .reinstall:
                subcommand = "reinstall"
            }
            return DependencyCommandPlan(
                summary: "\(action.buttonTitle) ffmpeg/ffprobe via Homebrew",
                executable: brew,
                arguments: [subcommand, "ffmpeg"]
            )
        }

        let script = verifiedInstaller(bin: managedBinDirectory, downloads: """
        fetch \(shellQuote(staticFFmpegArm64URL)) ffmpeg a90e3db6a3fd35f6074b013f948b1aa45b31c6375489d39e572bea3f18336584
        fetch \(shellQuote(staticFFprobeArm64URL)) ffprobe bb2db6f5d8cef919da12fbf592119a987202a8c060a886f3cab091f9cab90b64
        deploy ffmpeg
        deploy ffprobe
        """)
        return DependencyCommandPlan(
            summary: "\(action.buttonTitle) static arm64 \(tool.displayName) into App-Managed bin",
            executable: "/bin/zsh",
            arguments: ["-f", "-c", script]
        )
    }

    /// Builds ordered plans for "Install / Update All", deduplicating ffmpeg/ffprobe when both share one installer.
    public static func planAll(
        probes: [DependencyTool: DependencyProbeResult],
        homebrewPath: String?,
        managedBinDirectory: String = AppConstants.managedBinDirectory().path
    ) -> [DependencyCommandPlan] {
        var plans: [DependencyCommandPlan] = []
        let uvProbe = probes[.uv] ?? DependencyProbeResult(tool: .uv, executablePath: nil, source: .missing)
        let uvAction: DependencyAction = uvProbe.isInstalled ? .update : .install
        plans.append(
            plan(
                for: .uv,
                action: uvAction,
                probe: uvProbe,
                homebrewPath: homebrewPath,
                managedBinDirectory: managedBinDirectory
            )
        )

        let ffmpegProbe = probes[.ffmpeg] ?? DependencyProbeResult(tool: .ffmpeg, executablePath: nil, source: .missing)
        let ffprobeProbe = probes[.ffprobe] ?? DependencyProbeResult(tool: .ffprobe, executablePath: nil, source: .missing)
        let ffmpegAction: DependencyAction = (ffmpegProbe.isInstalled && ffprobeProbe.isInstalled) ? .update : .install
        plans.append(
            plan(
                for: .ffmpeg,
                action: ffmpegAction,
                probe: ffmpegProbe,
                homebrewPath: homebrewPath,
                managedBinDirectory: managedBinDirectory
            )
        )
        return plans
    }

    /// Builds a deterministic Homebrew command plan to install or upgrade `mpv` (providing `libmpv.2.dylib`).
    public static func planMPV(
        action: DependencyAction,
        homebrewPath: String?
    ) -> DependencyCommandPlan? {
        guard let brew = homebrewPath, !brew.isEmpty else { return nil }
        let subcommand: String
        switch action {
        case .install: subcommand = "install"
        case .update: subcommand = "upgrade"
        case .reinstall: subcommand = "reinstall"
        }
        return DependencyCommandPlan(
            summary: "\(action.buttonTitle) mpv via Homebrew",
            executable: brew,
            arguments: [subcommand, "mpv"]
        )
    }

    private static func planMKVToolNix(
        action: DependencyAction,
        probe: DependencyProbeResult,
        homebrewPath: String?
    ) -> DependencyCommandPlan {
        if let brew = homebrewPath, !brew.isEmpty {
            let subcommand: String
            switch action {
            case .install:
                subcommand = "install"
            case .update:
                subcommand = probe.isInstalled ? "upgrade" : "install"
            case .reinstall:
                subcommand = "reinstall"
            }
            return DependencyCommandPlan(
                summary: "\(action.buttonTitle) mkvtoolnix via Homebrew",
                executable: brew,
                arguments: [subcommand, "mkvtoolnix"]
            )
        }
        return DependencyCommandPlan(
            summary: "Install mkvtoolnix (requires Homebrew)",
            executable: "/bin/zsh",
            arguments: ["-c", "echo 'Apple Silicon Homebrew (/opt/homebrew/bin/brew) is required to auto-install mkvtoolnix. Install Homebrew or download MKVToolNix and use Locate…'; exit 1"]
        )
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
