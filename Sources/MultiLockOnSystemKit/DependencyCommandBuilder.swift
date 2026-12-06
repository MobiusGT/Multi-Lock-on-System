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
    /// Reliable static arm64 macOS build archive URLs used when Homebrew is not installed.
    public static let staticFFmpegArm64URL = "https://www.osxexperts.net/ffmpeg7arm.zip"
    public static let staticFFprobeArm64URL = "https://www.osxexperts.net/ffprobe7arm.zip"
    public static let uvStandaloneInstallURL = "https://astral.sh/uv/install.sh"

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
        // Homebrew-managed uv -> brew upgrade / reinstall
        if probe.source == .homebrew, let brew = homebrewPath {
            let subcommand = action == .reinstall ? "reinstall" : "upgrade"
            return DependencyCommandPlan(
                summary: "\(action.buttonTitle) uv via Homebrew",
                executable: brew,
                arguments: [subcommand, "uv"]
            )
        }

        // Standalone or App-Managed uv -> `uv self update`
        if (probe.source == .standalone || probe.source == .appManaged || probe.source == .custom),
           let execPath = probe.executablePath,
           action == .update
        {
            return DependencyCommandPlan(
                summary: "Update uv via uv self update",
                executable: execPath,
                arguments: ["self", "update"]
            )
        }

        // Installing or reinstalling when Homebrew is present
        if let brew = homebrewPath, probe.source == .missing || probe.source == .homebrew {
            let subcommand = action == .reinstall ? "reinstall" : "install"
            return DependencyCommandPlan(
                summary: "\(action.buttonTitle) uv via Homebrew",
                executable: brew,
                arguments: [subcommand, "uv"]
            )
        }

        // Standalone arm64 install into App-Managed bin directory when Homebrew is absent
        let quotedBin = shellQuote(managedBinDirectory)
        let script = """
        set -euo pipefail
        mkdir -p \(quotedBin)
        curl -LsSf \(shellQuote(uvStandaloneInstallURL)) | env UV_INSTALL_DIR=\(quotedBin) UV_NO_MODIFY_PATH=1 sh
        chmod +x \(quotedBin)/uv
        xattr -dr com.apple.quarantine \(quotedBin)/uv 2>/dev/null || true
        """
        return DependencyCommandPlan(
            summary: "\(action.buttonTitle) standalone uv into App-Managed bin",
            executable: "/bin/zsh",
            arguments: ["-c", script]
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
        if let brew = homebrewPath, probe.source != .appManaged {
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
                summary: "\(action.buttonTitle) ffmpeg/ffprobe via Homebrew",
                executable: brew,
                arguments: [subcommand, "ffmpeg"]
            )
        }

        // Without Homebrew: static arm64 download + unzip + chmod +x + remove quarantine into App-Managed bin.
        let quotedBin = shellQuote(managedBinDirectory)
        let script = """
        set -euo pipefail
        mkdir -p \(quotedBin)
        tmp_dir=$(mktemp -d)
        trap 'rm -rf "$tmp_dir"' EXIT
        curl -fL \(shellQuote(staticFFmpegArm64URL)) -o "$tmp_dir/ffmpeg.zip"
        curl -fL \(shellQuote(staticFFprobeArm64URL)) -o "$tmp_dir/ffprobe.zip"
        ditto -xk "$tmp_dir/ffmpeg.zip" "$tmp_dir/ffmpeg_out"
        ditto -xk "$tmp_dir/ffprobe.zip" "$tmp_dir/ffprobe_out"
        cp -f "$tmp_dir/ffmpeg_out/ffmpeg" \(quotedBin)/ffmpeg
        cp -f "$tmp_dir/ffprobe_out/ffprobe" \(quotedBin)/ffprobe
        chmod +x \(quotedBin)/ffmpeg \(quotedBin)/ffprobe
        xattr -dr com.apple.quarantine \(quotedBin)/ffmpeg \(quotedBin)/ffprobe 2>/dev/null || true
        """
        return DependencyCommandPlan(
            summary: "\(action.buttonTitle) static arm64 \(tool.displayName) into App-Managed bin",
            executable: "/bin/zsh",
            arguments: ["-c", script]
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
