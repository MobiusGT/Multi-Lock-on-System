import Testing
@testable import MultiLockOnSystemKit

@Suite("DependencyCommandBuilder")
struct DependencyCommandBuilderTests {
    private let managedBin = "/Users/tester/Library/Application Support/Multi Lock-on System/bin"

    @Test("Standalone uv update uses uv self update")
    func standaloneUVSelfUpdate() {
        let probe = DependencyProbeResult(
            tool: .uv,
            executablePath: "/Users/tester/.local/bin/uv",
            version: "0.6.10",
            source: .standalone
        )
        let plan = DependencyCommandBuilder.plan(
            for: .uv,
            action: .update,
            probe: probe,
            homebrewPath: "/opt/homebrew/bin/brew",
            managedBinDirectory: managedBin
        )
        #expect(plan.executable == "/Users/tester/.local/bin/uv")
        #expect(plan.arguments == ["self", "update"])
    }

    @Test("Homebrew uv update uses brew upgrade uv")
    func homebrewUVUpgrade() {
        let probe = DependencyProbeResult(
            tool: .uv,
            executablePath: "/opt/homebrew/bin/uv",
            version: "0.6.10",
            source: .homebrew
        )
        let plan = DependencyCommandBuilder.plan(
            for: .uv,
            action: .update,
            probe: probe,
            homebrewPath: "/opt/homebrew/bin/brew",
            managedBinDirectory: managedBin
        )
        #expect(plan.executable == "/opt/homebrew/bin/brew")
        #expect(plan.arguments == ["upgrade", "uv"])
    }

    @Test("ffmpeg uses brew install or upgrade when Homebrew is present")
    func homebrewFFmpegInstallAndUpgrade() {
        let missing = DependencyProbeResult(tool: .ffmpeg, executablePath: nil, source: .missing)
        let installPlan = DependencyCommandBuilder.plan(
            for: .ffmpeg,
            action: .install,
            probe: missing,
            homebrewPath: "/opt/homebrew/bin/brew",
            managedBinDirectory: managedBin
        )
        #expect(installPlan.executable == "/opt/homebrew/bin/brew")
        #expect(installPlan.arguments == ["install", "ffmpeg"])

        let installed = DependencyProbeResult(
            tool: .ffmpeg,
            executablePath: "/opt/homebrew/bin/ffmpeg",
            version: "7.1",
            source: .homebrew
        )
        let upgradePlan = DependencyCommandBuilder.plan(
            for: .ffmpeg,
            action: .update,
            probe: installed,
            homebrewPath: "/opt/homebrew/bin/brew",
            managedBinDirectory: managedBin
        )
        #expect(upgradePlan.executable == "/opt/homebrew/bin/brew")
        #expect(upgradePlan.arguments == ["upgrade", "ffmpeg"])
    }

    @Test("ffmpeg falls back to static arm64 download + chmod +x + quarantine strip when Homebrew is absent")
    func staticArm64FFmpegWithoutHomebrew() {
        let missing = DependencyProbeResult(tool: .ffmpeg, executablePath: nil, source: .missing)
        let plan = DependencyCommandBuilder.plan(
            for: .ffmpeg,
            action: .install,
            probe: missing,
            homebrewPath: nil,
            managedBinDirectory: managedBin
        )
        #expect(plan.executable == "/bin/zsh")
        #expect(plan.arguments.count == 2)
        let script = plan.arguments[1]
        #expect(script.contains(DependencyCommandBuilder.staticFFmpegArm64URL))
        #expect(script.contains(DependencyCommandBuilder.staticFFprobeArm64URL))
        #expect(script.contains("chmod +x"))
        #expect(script.contains("xattr -dr com.apple.quarantine"))
        #expect(script.contains(managedBin))
    }

    @Test("planAll builds uv and deduplicated ffmpeg suite plans")
    func planAllDeduplicatesFFmpegSuite() {
        let probes: [DependencyTool: DependencyProbeResult] = [
            .uv: DependencyProbeResult(tool: .uv, executablePath: "/opt/homebrew/bin/uv", source: .homebrew),
            .ffmpeg: DependencyProbeResult(tool: .ffmpeg, executablePath: nil, source: .missing),
            .ffprobe: DependencyProbeResult(tool: .ffprobe, executablePath: nil, source: .missing),
        ]
        let plans = DependencyCommandBuilder.planAll(
            probes: probes,
            homebrewPath: "/opt/homebrew/bin/brew",
            managedBinDirectory: managedBin
        )
        #expect(plans.count == 2)
        #expect(plans[0].arguments == ["upgrade", "uv"])
        #expect(plans[1].arguments == ["install", "ffmpeg"])
    }
}
