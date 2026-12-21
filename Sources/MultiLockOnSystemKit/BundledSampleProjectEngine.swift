import Foundation

// MARK: - Bundled CC0 Original Sample Project (12-16a)

/// One original cue inside the bundled CC0 sample episode.
public struct BundledSampleCueSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var text: String
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    public var speakerLabel: String
    public var isItalic: Bool
    public var isTypeset: Bool
    public var typesetCategory: String
    public var isVerified: Bool
    public var flagReasons: [String]
    public var qaNote: String

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        text: String,
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        speakerLabel: String = "",
        isItalic: Bool = false,
        isTypeset: Bool = false,
        typesetCategory: String = "",
        isVerified: Bool = false,
        flagReasons: [String] = [],
        qaNote: String = ""
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.speakerLabel = speakerLabel
        self.isItalic = isItalic
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.isVerified = isVerified
        self.flagReasons = flagReasons
        self.qaNote = qaNote
    }

    public var exportableCue: ExportableSubtitleCue {
        ExportableSubtitleCue(
            index: index,
            startMs: startMs,
            endMs: endMs,
            zone: zone,
            text: text,
            isItalic: isItalic,
            isTypeset: isTypeset,
            typesetCategory: typesetCategory,
            speakerLabel: speakerLabel
        )
    }
}

/// Complete Show Preset configuration bundled with the CC0 sample project.
public struct BundledSamplePresetSpec: Codable, Equatable, Sendable {
    public var name: String
    public var sourceLanguage: String
    public var hasTopZone: Bool
    public var honorificsPolicy: HonorificsPolicy
    public var glossaryEntries: [ShowGlossaryEntry]
    public var characterSheet: ShowCharacterSheet
    public var assStyleOptions: ASSStyleOptions
    public var assStyleProfile: ShowPresetASSStyleProfile
    public var staffCredits: ShowStaffCredits

    public init(
        name: String,
        sourceLanguage: String,
        hasTopZone: Bool,
        honorificsPolicy: HonorificsPolicy,
        glossaryEntries: [ShowGlossaryEntry],
        characterSheet: ShowCharacterSheet,
        assStyleOptions: ASSStyleOptions,
        assStyleProfile: ShowPresetASSStyleProfile,
        staffCredits: ShowStaffCredits
    ) {
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.hasTopZone = hasTopZone
        self.honorificsPolicy = honorificsPolicy
        self.glossaryEntries = glossaryEntries
        self.characterSheet = characterSheet
        self.assStyleOptions = assStyleOptions
        self.assStyleProfile = assStyleProfile
        self.staffCredits = staffCredits
    }
}

/// Materialized offline CC0 sample project payload ready for SwiftData insertion or headless export.
public struct BundledSampleProject: Equatable, Sendable {
    public var projectID: UUID
    public var title: String
    public var episodeStem: String
    public var durationSeconds: Double
    public var videoWidth: Int
    public var videoHeight: Int
    public var frameRate: Double
    public var preset: BundledSamplePresetSpec
    public var cues: [BundledSampleCueSpec]
    public var translatorNotes: [TranslatorNoteRecord]
    public var cc0Notice: String

    public init(
        projectID: UUID,
        title: String,
        episodeStem: String,
        durationSeconds: Double,
        videoWidth: Int,
        videoHeight: Int,
        frameRate: Double,
        preset: BundledSamplePresetSpec,
        cues: [BundledSampleCueSpec],
        translatorNotes: [TranslatorNoteRecord],
        cc0Notice: String
    ) {
        self.projectID = projectID
        self.title = title
        self.episodeStem = episodeStem
        self.durationSeconds = durationSeconds
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.frameRate = frameRate
        self.preset = preset
        self.cues = cues
        self.translatorNotes = translatorNotes
        self.cc0Notice = cc0Notice
    }
}

/// Files written to disk by `BundledSampleProjectEngine.writeSampleBundle(to:)`.
public struct BundledSampleExportResult: Codable, Equatable, Sendable {
    public var outputDirectory: String
    public var assPath: String
    public var srtPath: String
    public var presetJSONPath: String
    public var licensePath: String
    public var cueCount: Int
    public var translatorNoteCount: Int

    public init(
        outputDirectory: String,
        assPath: String,
        srtPath: String,
        presetJSONPath: String,
        licensePath: String,
        cueCount: Int,
        translatorNoteCount: Int
    ) {
        self.outputDirectory = outputDirectory
        self.assPath = assPath
        self.srtPath = srtPath
        self.presetJSONPath = presetJSONPath
        self.licensePath = licensePath
        self.cueCount = cueCount
        self.translatorNoteCount = translatorNoteCount
    }
}

/// Generates the 100% original CC0 bilingual anime-style sample project offline with zero third-party
/// copyrighted media or unlicensed font binaries.
public enum BundledSampleProjectEngine: Sendable {
    public static let sampleTitle = "MLS Sample — Rooftop Signal (CC0)"
    public static let samplePresetName = "Rooftop Signal (CC0 Sample)"
    public static let sampleStem = "rooftop_signal_cc0"

    /// Explicit CC0 1.0 Universal Public Domain Dedication authorship notice.
    public static let cc0NoticeText = """
    MLS Sample — Rooftop Signal (CC0 1.0 Universal — Public Domain Dedication)

    All dialogue, Japanese lines, ASCII Modified Hepburn romanization, signs, lyrics,
    translator notes, character sheets, glossary entries, and ASS style definitions in
    this bundled sample project are 100% original works authored specifically for
    Multi Lock-on System and dedicated to the public domain under CC0 1.0 Universal.

    Zero third-party copyrighted media, audio, video, or restricted font binaries are
    included. Styling uses standard macOS system fonts (Helvetica Neue) and operates
    fully offline without requiring external video files or network access.
    """

    /// Instantiates a fresh offline `BundledSampleProject` with unique IDs so repeated launches never collide.
    public static func makeSampleProject(projectID: UUID = UUID()) -> BundledSampleProject {
        let hanaID = UUID()
        let renID = UUID()

        let characterSheet = ShowCharacterSheet(
            characters: [
                CharacterSheetEntry(
                    id: hanaID,
                    canonicalName: "Hana",
                    aliases: ["Hana-san"],
                    japaneseName: "花",
                    japaneseReading: "Hana",
                    honorificPreference: "Addresses Ren as Ren-senpai",
                    firstPersonPronoun: "watashi",
                    speechRegisterAndMannerisms: "Polite, energetic club junior; crisp radio callouts.",
                    firstAppearanceEpisode: sampleTitle,
                    firstAppearanceMs: 1_200
                ),
                CharacterSheetEntry(
                    id: renID,
                    canonicalName: "Ren",
                    aliases: ["Ren-senpai", "Senpai"],
                    japaneseName: "蓮",
                    japaneseReading: "Ren",
                    honorificPreference: "Addresses Hana as Hana-san",
                    firstPersonPronoun: "ore",
                    speechRegisterAndMannerisms: "Calm, measured club senior; concise technical phrasing.",
                    firstAppearanceEpisode: sampleTitle,
                    firstAppearanceMs: 7_200
                ),
            ],
            relationships: [
                CharacterRelationshipRule(
                    speakerCharacterID: hanaID,
                    addresseeCharacterID: renID,
                    preferredAddressForm: "Ren-senpai",
                    honorificNote: "Retain -senpai in enm honorifics track."
                ),
                CharacterRelationshipRule(
                    speakerCharacterID: renID,
                    addresseeCharacterID: hanaID,
                    preferredAddressForm: "Hana-san",
                    honorificNote: "Retain -san in enm honorifics track."
                ),
            ]
        )

        let glossaryEntries: [ShowGlossaryEntry] = [
            ShowGlossaryEntry(term: "Hana", readingOrAlias: "花", category: "Name"),
            ShowGlossaryEntry(term: "Ren", readingOrAlias: "蓮", category: "Name"),
            ShowGlossaryEntry(term: "Green-Leaf Signal", readingOrAlias: "青葉の合図 (Aoba no Aizu)", category: "Term"),
            ShowGlossaryEntry(term: "Rooftop Observatory", readingOrAlias: "屋上観測所", category: "Place"),
        ]

        // Standard macOS system font only — zero third-party or unlicensed font binaries.
        let assStyleOptions = ASSStyleOptions(
            assFontName: "Helvetica Neue",
            assFontSize: 48,
            assOutlineWidth: 2.0,
            assShadowDepth: 1.0,
            assMarginV: 40,
            globalTimingOffsetMs: 0
        )
        let assStyleProfile = ShowPresetASSStyleProfile.mlsDefault(from: assStyleOptions)

        let staffCredits = ShowStaffCredits(
            translation: "Multi Lock-on System (CC0)",
            editing: "Multi Lock-on System (CC0)",
            timing: "Multi Lock-on System (CC0)",
            qc: "Multi Lock-on System (CC0)",
            groupName: "MLS-CC0"
        )

        let preset = BundledSamplePresetSpec(
            name: samplePresetName,
            sourceLanguage: "jpn",
            hasTopZone: true,
            honorificsPolicy: .flagMismatches,
            glossaryEntries: glossaryEntries,
            characterSheet: characterSheet,
            assStyleOptions: assStyleOptions,
            assStyleProfile: assStyleProfile,
            staffCredits: staffCredits
        )

        let cue7ID = UUID()
        let cues: [BundledSampleCueSpec] = [
            BundledSampleCueSpec(
                index: 1,
                startMs: 1_200,
                endMs: 4_100,
                zone: .bottom,
                text: "Ren-senpai, the rooftop antenna is picking up a signal!",
                sttOriginal: "先輩、屋上のアンテナが反応してます！",
                sttRomanized: "Senpai, okujou no antena ga hannou shitemasu!",
                sttEnglish: "Ren-senpai, the rooftop antenna is picking up a signal!",
                speakerLabel: "Hana",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 2,
                startMs: 4_200,
                endMs: 7_000,
                zone: .top,
                text: "ROOFTOP OBSERVATORY — SECTOR 4",
                sttOriginal: "屋上観測所・第4区画",
                sttRomanized: "Okujou Kansokusho - Dai-4 Kukaku",
                sttEnglish: "ROOFTOP OBSERVATORY — SECTOR 4",
                isTypeset: true,
                typesetCategory: "sign",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 3,
                startMs: 7_200,
                endMs: 9_800,
                zone: .bottom,
                text: "Hana-san, lock the frequency for me.",
                sttOriginal: "花さん、周波数を固定してくれ。",
                sttRomanized: "Hana-san, shuuhasuu o kotei shite kure.",
                sttEnglish: "Hana-san, lock the frequency for me.",
                speakerLabel: "Ren",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 4,
                startMs: 10_100,
                endMs: 12_700,
                zone: .bottom,
                text: "Copy that! Starting the recording now.",
                sttOriginal: "了解！記録を開始します。",
                sttRomanized: "Ryoukai! Kiroku o kaishi shimasu.",
                sttEnglish: "Copy that! Starting the recording now.",
                speakerLabel: "Hana",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 5,
                startMs: 12_900,
                endMs: 15_800,
                zone: .top,
                text: "SIGNAL LOCK: 142.85 MHz",
                sttOriginal: "信号固定：142.85 MHz",
                sttRomanized: "Shingou Kotei: 142.85 MHz",
                sttEnglish: "SIGNAL LOCK: 142.85 MHz",
                isTypeset: true,
                typesetCategory: "sign",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 6,
                startMs: 16_200,
                endMs: 20_400,
                zone: .top,
                text: "♪ A voice reaching across the night sky ♪",
                sttOriginal: "夜空を越えて届く声",
                sttRomanized: "Yozora o koete todoku koe",
                sttEnglish: "A voice reaching across the night sky",
                isItalic: true,
                isVerified: true
            ),
            BundledSampleCueSpec(
                id: cue7ID,
                index: 7,
                startMs: 21_000,
                endMs: 23_800,
                zone: .bottom,
                text: "So this is the Green-Leaf Signal.",
                sttOriginal: "これが『青葉の合図』か。",
                sttRomanized: "Kore ga 'Aoba no Aizu' ka.",
                sttEnglish: "So this is the Green-Leaf Signal.",
                speakerLabel: "Ren",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 8,
                startMs: 24_200,
                endMs: 26_700,
                zone: .bottom,
                text: "The static is clearing up.",
                sttOriginal: "ノイズが減ってきました。",
                sttRomanized: "Noizu ga hette kimashita.",
                sttEnglish: "The static is clearing up.",
                speakerLabel: "Hana",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 9,
                startMs: 27_100,
                endMs: 30_200,
                zone: .bottom,
                text: "Someone is transmitting from the far tower.",
                sttOriginal: "誰かが向こうの塔から送っている。",
                sttRomanized: "Dareka ga mukou no tou kara okutte iru.",
                sttEnglish: "Someone is transmitting from the far tower.",
                speakerLabel: "Ren",
                isVerified: true
            ),
            // Cue 10: intentional CPS + line-length + double-space QC warning for immediate QC Fix-It & Smart Rewrap testing.
            BundledSampleCueSpec(
                index: 10,
                startMs: 30_600,
                endMs: 31_800,
                zone: .bottom,
                text: "Wait, the backup relay on the north wing just  rebooted itself and switched channels!",
                sttOriginal: "待ってください、北棟の予備中継器が勝手に再起動してチャンネルを切り替えてます！",
                sttRomanized: "Matte kudasai, kitatou no yobi chuukeiki ga katte ni saikidou shite channeru o kirikaetemasu!",
                sttEnglish: "Wait, the backup relay on the north wing just rebooted itself and switched channels!",
                speakerLabel: "Hana",
                isVerified: false,
                flagReasons: ["Fast reading speed (> 22 CPS)", "Single line exceeds 42 characters"],
                qaNote: "Sample QC cue: try Smart Rewrap and QC Fix-It on this line."
            ),
            BundledSampleCueSpec(
                index: 11,
                startMs: 32_200,
                endMs: 35_000,
                zone: .bottom,
                text: "Stay calm. Let's write down the coordinates.",
                sttOriginal: "慌てるな。座標を書き留めよう。",
                sttRomanized: "Awateru na. Zahyou o kakitomeyou.",
                sttEnglish: "Stay calm. Let's write down the coordinates.",
                speakerLabel: "Ren",
                isVerified: true
            ),
            BundledSampleCueSpec(
                index: 12,
                startMs: 35_400,
                endMs: 38_800,
                zone: .bottom,
                text: "Right, Ren-senpai! Let's check again tomorrow.",
                sttOriginal: "はい、先輩！明日また確認しましょう。",
                sttRomanized: "Hai, senpai! Ashita mata kakunin shimashou.",
                sttEnglish: "Right, Ren-senpai! Let's check again tomorrow.",
                speakerLabel: "Hana",
                isVerified: true
            ),
        ]

        let translatorNote = TranslatorNoteRecord(
            cueID: cue7ID,
            startMs: 21_000,
            endMs: 23_800,
            noteText: "\"Aoba no Aizu\" literally means \"Fresh-Leaf Signal\" — the radio club's code name for the evening test beacon.",
            category: "Terminology",
            visibility: .releaseNotesMarkdown
        )

        return BundledSampleProject(
            projectID: projectID,
            title: sampleTitle,
            episodeStem: sampleStem,
            durationSeconds: 42.0,
            videoWidth: 1920,
            videoHeight: 1080,
            frameRate: 23.976,
            preset: preset,
            cues: cues,
            translatorNotes: [translatorNote],
            cc0Notice: cc0NoticeText
        )
    }

    /// Writes the CC0 sample `.ass`, `.srt`, preset JSON, and CC0 notice files to `directory`.
    public static func writeSampleBundle(
        to directory: URL,
        sample: BundledSampleProject = makeSampleProject()
    ) throws -> BundledSampleExportResult {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let exportableCues = sample.cues.map(\.exportableCue)
        let options = SubtitleExportOptions(
            exportSRT: true,
            exportASS: true,
            exportVTT: false,
            exportPGSSUP: false,
            exportReleaseNotes: false,
            videoWidth: sample.videoWidth,
            videoHeight: sample.videoHeight,
            title: sample.title,
            presetName: sample.preset.name,
            sourceLanguage: sample.preset.sourceLanguage,
            assStyle: sample.preset.assStyleOptions,
            assStyleProfile: sample.preset.assStyleProfile,
            staffCredits: sample.preset.staffCredits,
            translatorNotes: sample.translatorNotes
        )

        let assURL = directory.appending(path: "\(sample.episodeStem).ass", directoryHint: .notDirectory)
        let srtURL = directory.appending(path: "\(sample.episodeStem).srt", directoryHint: .notDirectory)
        let presetURL = directory.appending(path: "\(sample.episodeStem)_preset.json", directoryHint: .notDirectory)
        let licenseURL = directory.appending(path: "\(sample.episodeStem)_LICENSE_CC0.txt", directoryHint: .notDirectory)

        let assContent = ASSExporter.render(exportableCues, options: options)
        let srtContent = SRTExporter.render(exportableCues, timingOffsetMs: 0)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let presetData = try encoder.encode(sample.preset)
        let presetJSON = String(decoding: presetData, as: UTF8.self) + "\n"

        let files = [(assURL, assContent), (srtURL, srtContent), (presetURL, presetJSON), (licenseURL, sample.cc0Notice + "\n")]
        let fm = FileManager.default
        for (target, _) in files {
            var info = stat()
            guard lstat(target.path, &info) != 0, errno == ENOENT else {
                throw SubtitleExportError.writeFailed(fileName: target.lastPathComponent, reason: "Choose an empty sample folder.")
            }
        }
        let staging = directory.appending(path: ".mls-sample-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let staged = try files.map { target, text in
            let source = staging.appending(path: target.lastPathComponent)
            try Data(text.utf8).write(to: source, options: .withoutOverwriting)
            return (source, target)
        }
        var promoted: [(URL, URL)] = []
        do {
            for (source, target) in staged {
                try Task.checkCancellation()
                // link(2) fails exclusively if a concurrent creator has occupied this name.
                try fm.linkItem(at: source, to: target)
                promoted.append((source, target))
            }
        } catch {
            for (source, target) in promoted where ExportFileSafety.sameFile(source, target) {
                try? fm.removeItem(at: target)
            }
            throw error
        }

        return BundledSampleExportResult(
            outputDirectory: directory.path,
            assPath: assURL.path,
            srtPath: srtURL.path,
            presetJSONPath: presetURL.path,
            licensePath: licenseURL.path,
            cueCount: sample.cues.count,
            translatorNoteCount: sample.translatorNotes.count
        )
    }
}
