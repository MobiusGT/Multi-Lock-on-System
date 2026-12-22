import Testing
@testable import MultiLockOnSystemKit

@Suite("DependencyResolver")
struct DependencyResolverTests {
    private let env = DependencySearchEnvironment(
        homeDirectory: "/Users/tester",
        appManagedBinDirectory: "/Users/tester/Library/Application Support/Multi Lock-on System/bin",
        pathEntries: ["/usr/bin", "/bin", "/custom/tools/bin"]
    )

    @Test("Ordered search directories follow deterministic Apple Silicon priority")
    func deterministicSearchOrder() {
        let dirs = env.orderedSearchDirectories
        #expect(dirs == [
            "/opt/homebrew/bin",
            "/Users/tester/.local/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/custom/tools/bin",
            "/Users/tester/Library/Application Support/Multi Lock-on System/bin",
        ])
    }

    @Test("Custom override takes highest priority and classifies as Custom")
    func customOverrideWins() {
        let custom = "/opt/custom/ffmpeg"
        let result = DependencyResolver.resolve(
            tool: .ffmpeg,
            customOverridePath: custom,
            environment: env,
            isExecutable: { $0 == custom || $0 == "/opt/homebrew/bin/ffmpeg" },
            resolveSymlink: { $0 }
        )
        #expect(result.executablePath == custom)
        #expect(result.source == .custom)
        #expect(result.isInstalled)
    }

    @Test("Probes Homebrew ahead of Standalone and App-Managed")
    func homebrewPriorityAndClassification() {
        let result = DependencyResolver.resolve(
            tool: .uv,
            environment: env,
            isExecutable: {
                $0 == "/opt/homebrew/bin/uv"
                    || $0 == "/Users/tester/.local/bin/uv"
                    || $0 == "/Users/tester/Library/Application Support/Multi Lock-on System/bin/uv"
            },
            resolveSymlink: { path in
                path == "/opt/homebrew/bin/uv" ? "/opt/homebrew/Cellar/uv/0.6.14/bin/uv" : path
            }
        )
        #expect(result.executablePath == "/opt/homebrew/bin/uv")
        #expect(result.source == .homebrew)
    }

    @Test("Classifies ~/.local/bin install as Standalone")
    func standaloneLocalBinClassification() {
        let result = DependencyResolver.resolve(
            tool: .uv,
            environment: env,
            isExecutable: { $0 == "/Users/tester/.local/bin/uv" },
            resolveSymlink: { $0 }
        )
        #expect(result.executablePath == "/Users/tester/.local/bin/uv")
        #expect(result.source == .standalone)
    }

    @Test("Classifies Application Support bin as App-Managed")
    func appManagedClassification() {
        let managedPath = "/Users/tester/Library/Application Support/Multi Lock-on System/bin/ffmpeg"
        let result = DependencyResolver.resolve(
            tool: .ffmpeg,
            environment: env,
            isExecutable: { $0 == managedPath },
            resolveSymlink: { $0 }
        )
        #expect(result.executablePath == managedPath)
        #expect(result.source == .appManaged)
    }

    @Test("Returns Missing when binary is absent from all search paths")
    func missingToolClassification() {
        let result = DependencyResolver.resolve(
            tool: .ffprobe,
            environment: env,
            isExecutable: { _ in false },
            resolveSymlink: { $0 }
        )
        #expect(result.executablePath == nil)
        #expect(result.source == .missing)
        #expect(!result.isInstalled)
    }

    @Test("Parses uv, ffmpeg, and ffprobe version strings")
    func parsesToolVersions() {
        #expect(DependencyVersionParser.parse(tool: .uv, output: "uv 0.6.14 (abc1234 2026-03-01)") == "0.6.14")
        #expect(
            DependencyVersionParser.parse(
                tool: .ffmpeg,
                output: "ffmpeg version 7.1.1 Copyright (c) 2000-2024 the FFmpeg developers\nbuilt with clang"
            ) == "7.1.1"
        )
        #expect(
            DependencyVersionParser.parse(
                tool: .ffprobe,
                output: "ffprobe version 7.1.1 Copyright (c) 2000-2024"
            ) == "7.1.1"
        )
    }

    @Test("ReadinessSummary builds expected banner message when tools are missing")
    func readinessBannerMessage() {
        let probes: [DependencyTool: DependencyProbeResult] = [
            .ffmpeg: DependencyProbeResult(tool: .ffmpeg, executablePath: nil, source: .missing),
            .uv: DependencyProbeResult(tool: .uv, executablePath: nil, source: .missing),
        ]
        let summary = ReadinessSummary.evaluate(
            presetName: "Max Accuracy",
            requiredTools: [.ffmpeg, .uv],
            probes: probes
        )
        #expect(!summary.isReady)
        #expect(summary.bannerTitle == "Missing tools for Max Accuracy: ffmpeg, uv")
    }
}
