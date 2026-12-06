import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-031 Dynamic libmpv Resolution & Homebrew mpv Update Parsing")
struct MPVLibraryLoaderTests {
    @Test("Auto preference prioritizes IINA bundled libmpv.2.dylib before Homebrew mpv")
    func autoResolutionOrder() {
        let candidates = MPVLibraryResolver.candidates(for: .auto)
        #expect(candidates.count == 3)
        #expect(candidates[0].sourceKind == .iina)
        #expect(candidates[0].path == MPVLibraryResolver.iinaDylibPath)
        #expect(candidates[1].sourceKind == .homebrew)
        #expect(candidates[1].path == MPVLibraryResolver.homebrewDylibPath)

        // When both exist, Auto selects IINA
        let both = MPVLibraryResolver.resolve(
            preference: .auto,
            fileExists: { $0 == MPVLibraryResolver.iinaDylibPath || $0 == MPVLibraryResolver.homebrewDylibPath },
            readIINAVersion: { "1.5.1" },
            readHomebrewMPVVersion: { "0.40.0" }
        )
        #expect(both.isAvailable)
        #expect(both.sourceKind == .iina)
        #expect(both.displayTitle == "IINA v1.5.1")

        // When only Homebrew exists, Auto falls back cleanly to Homebrew mpv
        let brewOnly = MPVLibraryResolver.resolve(
            preference: .auto,
            fileExists: { $0 == MPVLibraryResolver.homebrewDylibPath },
            readIINAVersion: { nil },
            readHomebrewMPVVersion: { "0.40.0" }
        )
        #expect(brewOnly.isAvailable)
        #expect(brewOnly.sourceKind == .homebrew)
        #expect(brewOnly.displayTitle == "Homebrew mpv v0.40.0")
    }

    @Test("Explicit Homebrew, IINA, and Custom preferences honor exact selection and missing fallback")
    func explicitPreferences() {
        let brewPref = MPVLibraryResolver.resolve(
            preference: .homebrew,
            fileExists: { $0 == MPVLibraryResolver.iinaDylibPath || $0 == MPVLibraryResolver.homebrewDylibPath },
            readIINAVersion: { "1.5.1" },
            readHomebrewMPVVersion: { "0.40.0" }
        )
        #expect(brewPref.sourceKind == .homebrew)

        let iinaMissing = MPVLibraryResolver.resolve(
            preference: .iina,
            fileExists: { $0 == MPVLibraryResolver.homebrewDylibPath }
        )
        #expect(!iinaMissing.isAvailable)
        #expect(iinaMissing.sourceKind == .missing)
        #expect(iinaMissing.compactBadgeTitle == "Install mpv")

        let custom = MPVLibraryResolver.resolve(
            preference: .custom,
            customPath: "/tmp/custom-libmpv.2.dylib",
            fileExists: { $0 == "/tmp/custom-libmpv.2.dylib" }
        )
        #expect(custom.isAvailable)
        #expect(custom.sourceKind == .custom)
        #expect(custom.dylibPath == "/tmp/custom-libmpv.2.dylib")
    }

    @Test("Reads CFBundleShortVersionString from synthetic IINA Info.plist cleanly")
    func readsIINAInfoPlistVersion() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "mlos-iina-plist-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleShortVersionString</key>
            <string>1.5.1</string>
        </dict></plist>
        """
        try plistXML.write(to: tmp, atomically: true, encoding: .utf8)
        #expect(MPVLibraryResolver.readBundleShortVersion(plistPath: tmp.path) == "1.5.1")
        #expect(MPVLibraryResolver.readBundleShortVersion(plistPath: "/tmp/does-not-exist-\(UUID()).plist") == nil)
    }

    @Test("Parses brew outdated --verbose mpv output accurately")
    func parsesBrewOutdatedMPV() {
        let outdated = MPVLibraryResolver.parseBrewOutdatedMPV(output: "mpv (0.39.0_1) < 0.40.0\n")
        #expect(outdated?.installed == "0.39.0_1")
        #expect(outdated?.available == "0.40.0")

        let plain = MPVLibraryResolver.parseBrewOutdatedMPV(output: "mpv\n")
        #expect(plain?.available == "update available")

        #expect(MPVLibraryResolver.parseBrewOutdatedMPV(output: "") == nil)
        #expect(MPVLibraryResolver.parseBrewOutdatedMPV(output: "ffmpeg (7.1.0) < 7.1.1\n") == nil)
    }

    @Test("Formats packed libmpv client API version and builds brew mpv install/upgrade commands")
    func clientVersionAndBrewCommandPlans() {
        let packed: UInt64 = (2 << 16) | 3
        #expect(MPVLibraryResolver.formatClientAPIVersion(packed) == "API 2.3")

        let installPlan = DependencyCommandBuilder.planMPV(action: .install, homebrewPath: "/opt/homebrew/bin/brew")
        #expect(installPlan?.arguments == ["install", "mpv"])

        let upgradePlan = DependencyCommandBuilder.planMPV(action: .update, homebrewPath: "/opt/homebrew/bin/brew")
        #expect(upgradePlan?.arguments == ["upgrade", "mpv"])

        #expect(DependencyCommandBuilder.planMPV(action: .install, homebrewPath: nil) == nil)
    }
}
