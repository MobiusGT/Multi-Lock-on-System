import Foundation
import MultiLockOnSystemKit
import Testing
@testable import MultiLockOnSystem

@Suite("Show Preset JSON bundle · ASS typography (12-14a)")
struct ShowPresetBundleTypographyTests {
    private func makeBundle(profile: ShowPresetASSStyleProfile?) -> ShowPresetBundle {
        ShowPresetBundle(
            name: "Celestial Being",
            sourceLanguage: "jpn",
            hasTopZone: true,
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            timingRules: .default,
            assStyle: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Lockon Stratos", category: "Name")],
            honorificsPolicy: .keep,
            skipOPEDChaptersInOCR: false,
            ignoredSignStyles: [],
            openingStyles: ["OP-Romaji"],
            endingStyles: [],
            assStyleProfile: profile
        )
    }

    private func temporaryJSONURL() throws -> (root: URL, file: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShowPresetBundleTypographyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (root, root.appendingPathComponent("Celestial Being.json"))
    }

    @Test("Bundles round-trip the profile and omit the key when nil")
    func roundTrip() async throws {
        let (root, url) = try temporaryJSONURL()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = ASSStyleStarterPreset.classicFansub.profile
        profile.typesetStyle.fontName = "@Hiragino Mincho ProN"
        try await makeBundle(profile: profile).write(to: url, openingPath: nil, endingPath: nil)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("\"assStyleProfile\""))
        let decoded = try await ShowPresetBundle.read(from: url)
        #expect(decoded.assStyleProfile == profile)
        #expect(decoded.openingStyles == ["OP-Romaji"])

        try await makeBundle(profile: nil).write(to: url, openingPath: nil, endingPath: nil)
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("assStyleProfile"))
        #expect(try await ShowPresetBundle.read(from: url).assStyleProfile == nil)
    }

    @Test("Bundles written before 12-14a still import with the built-in styles")
    func legacyBundle() async throws {
        let (root, url) = try temporaryJSONURL()
        defer { try? FileManager.default.removeItem(at: root) }

        try await makeBundle(profile: nil).write(to: url, openingPath: nil, endingPath: nil)
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object.removeValue(forKey: "customHonorifics")
        object.removeValue(forKey: "characterVoiceNotes")
        try JSONSerialization.data(withJSONObject: object).write(to: url)

        let decoded = try await ShowPresetBundle.read(from: url)
        #expect(decoded.assStyleProfile == nil)
        #expect(decoded.name == "Celestial Being")
    }

    @Test("Typography font names are screened for local paths before sharing")
    func privateFontPathRejected() async throws {
        let (root, url) = try temporaryJSONURL()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = ASSStyleStarterPreset.cleanStreaming.profile
        profile.defaultStyle.fontName = "/Users/someone/Fonts/Private.otf"
        await #expect(throws: ShowPresetBundle.BundleError.self) {
            try await makeBundle(profile: profile).write(to: url, openingPath: nil, endingPath: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Bundles round-trip Staff Credits and Filename Template, stay legacy-compatible, and reject local paths")
    func staffCreditsAndFilenameTemplateRoundTrip() async throws {
        let (root, url) = try temporaryJSONURL()
        defer { try? FileManager.default.removeItem(at: root) }

        var bundle = makeBundle(profile: nil)
        bundle.staffCredits = ShowStaffCredits(
            translation: "Setsuna",
            editing: "Lockon",
            timing: "Allelujah",
            qc: "Tieria",
            groupName: "Celestial"
        )
        bundle.exportFilenameTemplate = "[{group}] {show} - {ep:02}.{lang}.{ext}"

        try await bundle.write(to: url, openingPath: nil, endingPath: nil)
        let decoded = try await ShowPresetBundle.read(from: url)
        #expect(decoded.staffCredits == bundle.staffCredits)
        #expect(decoded.exportFilenameTemplate == bundle.exportFilenameTemplate)

        // Private path in filename template is rejected before writing.
        let badURL = root.appendingPathComponent("Bad.json")
        var privateBundle = makeBundle(profile: nil)
        privateBundle.exportFilenameTemplate = "/Users/someone/{show}.{ext}"
        await #expect(throws: ShowPresetBundle.BundleError.self) {
            try await privateBundle.write(to: badURL, openingPath: nil, endingPath: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: badURL.path))
    }
}
