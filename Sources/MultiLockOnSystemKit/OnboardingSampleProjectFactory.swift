import Foundation

// MARK: - 19v Layer 1 Onboarding Sample Episode ("Rooftop Signal")

/// One deterministic cue inside the onboarding *Rooftop Signal* sample episode.
public struct OnboardingSampleCueSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var engineAText: String
    public var engineBText: String
    public var text: String
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    /// Canonical MOSS speaker label (`"[S01]"` / `"[S02]"` for dialogue cues, empty for signs).
    public var speakerLabel: String
    /// Preserved raw MOSS speaker tag (`"[S01]"` / `"[S02]"`).
    public var rawSpeakerTag: String
    public var isItalic: Bool
    public var isTypeset: Bool
    public var typesetCategory: String
    public var isVerified: Bool
    public var flagReasons: [String]
    public var qaNote: String

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        engineAText: String? = nil,
        engineBText: String? = nil,
        text: String,
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        speakerLabel: String = "",
        rawSpeakerTag: String = "",
        isItalic: Bool = false,
        isTypeset: Bool = false,
        typesetCategory: String = "",
        isVerified: Bool = true,
        flagReasons: [String] = [],
        qaNote: String = ""
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.engineAText = engineAText ?? text
        self.engineBText = engineBText ?? text
        self.text = text
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.speakerLabel = speakerLabel
        self.rawSpeakerTag = rawSpeakerTag
        self.isItalic = isItalic
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.isVerified = isVerified
        self.flagReasons = flagReasons
        self.qaNote = qaNote
    }

    public var isFlagged: Bool {
        !isVerified || !flagReasons.isEmpty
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

    public var mossCueSnapshot: MOSSSpeakerCueSnapshot {
        MOSSSpeakerCueSnapshot(
            id: id,
            index: index,
            startMs: startMs,
            endMs: endMs,
            text: text,
            speakerLabel: speakerLabel,
            rawSpeakerTag: rawSpeakerTag,
            isSign: isTypeset,
            isNoise: false
        )
    }
}

/// Complete, 100% original, deterministic offline sample episode for first-launch onboarding.
public struct OnboardingSampleEpisode: Equatable, Sendable {
    public var projectID: UUID
    public var presetID: UUID
    public var title: String
    public var episodeStem: String
    public var durationSeconds: Double
    public var videoWidth: Int
    public var videoHeight: Int
    public var frameRate: Double
    public var preset: BundledSamplePresetSpec
    public var cues: [OnboardingSampleCueSpec]
    public var translatorNotes: [TranslatorNoteRecord]
    public var songBlock: ImportedKaraokeBlock
    public var karaokeState: ZGMFXKaraokeState
    public var cc0Notice: String

    public var flaggedCueCount: Int {
        cues.count(where: \.isFlagged)
    }

    public var mossSpeakerTags: [String] {
        let tags = Set(cues.compactMap { MOSSSpeakerMappingEngine.canonicalTag(for: $0.speakerLabel) })
        return tags.sorted(by: MOSSSpeakerMappingEngine.naturalSortOrder)
    }

    public init(
        projectID: UUID,
        presetID: UUID,
        title: String,
        episodeStem: String,
        durationSeconds: Double,
        videoWidth: Int,
        videoHeight: Int,
        frameRate: Double,
        preset: BundledSamplePresetSpec,
        cues: [OnboardingSampleCueSpec],
        translatorNotes: [TranslatorNoteRecord],
        songBlock: ImportedKaraokeBlock,
        karaokeState: ZGMFXKaraokeState,
        cc0Notice: String
    ) {
        self.projectID = projectID
        self.presetID = presetID
        self.title = title
        self.episodeStem = episodeStem
        self.durationSeconds = durationSeconds
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.frameRate = frameRate
        self.preset = preset
        self.cues = cues
        self.translatorNotes = translatorNotes
        self.songBlock = songBlock
        self.karaokeState = karaokeState
        self.cc0Notice = cc0Notice
    }
}

/// Pure, deterministic launch-policy helper deciding whether the Layer 1 Welcome Sheet
/// should auto-present on startup without ever interrupting existing users or automated runs.
public enum OnboardingLaunchPolicy: Sendable {
    /// Returns `true` only when the user has zero existing projects, Show Presets and saved comparisons, did not
    /// just get a damaged or missing library back, has not dismissed/completed welcome, and the app is running interactively (never during tests, snapshots, seed runs,
    /// isolated test stores, or `--selftest`).
    public static func shouldPresentWelcomeOnLaunch(
        existingProjectCount: Int,
        existingPresetCount: Int = 0,
        hasSavedComparisons: Bool = false,
        didRecoverLibrary: Bool = false,
        hasDismissedWelcome: Bool,
        isAutomatedOrHeadlessRun: Bool
    ) -> Bool {
        existingProjectCount == 0 && existingPresetCount == 0 && !hasSavedComparisons && !didRecoverLibrary
            && !hasDismissedWelcome && !isAutomatedOrHeadlessRun
    }

    /// Detects headless unit tests, snapshot capture, self-test, seed runs, and `APP_STORE` overrides.
    public static func isAutomatedOrHeadlessProcess(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = CommandLine.arguments,
        processName: String = ProcessInfo.processInfo.processName,
        isTestBundleLoaded: Bool = NSClassFromString("XCTestCase") != nil
    ) -> Bool {
        if isTestBundleLoaded { return true }
        let lowerProcess = processName.lowercased()
        if lowerProcess.contains("xctest") || lowerProcess.contains("swiftpm-testing-helper") {
            return true
        }
        if arguments.contains("--selftest") { return true }
        let blockingEnvKeys = [
            "XCTestConfigurationFilePath",
            "SWIFT_TEST_FILTER",
            "APP_SNAPSHOT",
            "APP_SEED",
            "APP_STORE",
            "MLS_DISABLE_ONBOARDING",
        ]
        for key in blockingEnvKeys {
            if let value = environment[key], !value.isEmpty {
                return true
            }
        }
        return false
    }
}

/// Deterministic factory building the lightweight, 100% original CC0 *Rooftop Signal* onboarding
/// sample episode with MOSS `[S01]` / `[S02]` speaker tags, 2 Character Sheet profiles, flagged
/// QC items, and 1 timed Romaji + Japanese Song Block ready to preview in Karaoke Studio.
public enum OnboardingSampleProjectFactory: Sendable {
    public static let sampleTitle = "Rooftop Signal"
    public static let samplePresetName = "Rooftop Signal (Sample Show)"
    public static let sampleStem = "rooftop_signal_sample"
    public static let songBlockName = "Rooftop Signal OP"

    // Fixed deterministic RFC-4122 UUIDs so repeated factory calls are 100% byte-identical
    // and AppModel can detect/reuse an existing onboarding sample episode idempotently.
    public static let sampleProjectID = fixedUUID(0x0001)
    public static let samplePresetID = fixedUUID(0x0002)
    public static let hanaCharacterID = fixedUUID(0x0010)
    public static let renCharacterID = fixedUUID(0x0011)
    public static let songBlockID = fixedUUID(0x0020)

    public static let cc0NoticeText = """
    Rooftop Signal — Onboarding Sample Episode (CC0 1.0 Universal)

    Every subtitle line, Japanese transcript, ASCII Modified Hepburn romanization, sign,
    karaoke lyric, character profile, glossary entry, and translator note in this sample
    episode is 100% original and dedicated to the public domain under CC0 1.0 Universal.

    Zero copyrighted media files, video blobs, or third-party font binaries are bundled.
    """

    private static func fixedUUID(_ suffix: UInt16) -> UUID {
        let hex = String(format: "%04X", suffix)
        return UUID(uuidString: "A10B19F0-519A-4C00-8D1E-00000000\(hex)")!
    }

    /// Generates the deterministic *Rooftop Signal* sample episode offline.
    public static func makeSampleEpisode() -> OnboardingSampleEpisode {
        let characterSheet = makeCharacterSheet()
        let glossaryEntries = makeGlossaryEntries()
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

        let cues = makeCues()
        let noteCueID = cues[5].id
        let translatorNote = TranslatorNoteRecord(
            id: fixedUUID(0x0201),
            cueID: noteCueID,
            startMs: cues[5].startMs,
            endMs: cues[5].endMs,
            noteText: "\"Aoba no Aizu\" literally means \"Green-Leaf Signal\" — the radio club's code name for the evening test beacon.",
            category: "Terminology",
            visibility: .releaseNotesMarkdown,
            updatedAtMs: 1_735_689_600_000
        )

        let songBlock = makeSongBlock()
        let karaokeState = makeKaraokeState(songBlock: songBlock)

        return OnboardingSampleEpisode(
            projectID: sampleProjectID,
            presetID: samplePresetID,
            title: sampleTitle,
            episodeStem: sampleStem,
            durationSeconds: 48.0,
            videoWidth: 1920,
            videoHeight: 1080,
            frameRate: 23.976,
            preset: preset,
            cues: cues,
            translatorNotes: [translatorNote],
            songBlock: songBlock,
            karaokeState: karaokeState,
            cc0Notice: cc0NoticeText
        )
    }

    private static func makeCharacterSheet() -> ShowCharacterSheet {
        let hanaStyle = CharacterDialogueStyleOverride(primaryColorHex: "#5EC8FF")
        let renStyle = CharacterDialogueStyleOverride(primaryColorHex: "#FFD166")

        return ShowCharacterSheet(
            characters: [
                CharacterSheetEntry(
                    id: hanaCharacterID,
                    canonicalName: "Hana",
                    aliases: ["Hana-san"],
                    japaneseName: "花",
                    japaneseReading: "Hana",
                    honorificPreference: "Addresses Ren as Ren-senpai",
                    firstPersonPronoun: "watashi",
                    speechRegisterAndMannerisms: "Polite, energetic radio club junior; crisp frequency callouts.",
                    firstAppearanceEpisode: sampleTitle,
                    firstAppearanceMs: 1_200,
                    dialogueStyleOverride: hanaStyle
                ),
                CharacterSheetEntry(
                    id: renCharacterID,
                    canonicalName: "Ren",
                    aliases: ["Ren-senpai", "Senpai"],
                    japaneseName: "蓮",
                    japaneseReading: "Ren",
                    honorificPreference: "Addresses Hana as Hana-san",
                    firstPersonPronoun: "ore",
                    speechRegisterAndMannerisms: "Calm, measured radio club senior; concise technical phrasing.",
                    firstAppearanceEpisode: sampleTitle,
                    firstAppearanceMs: 7_200,
                    dialogueStyleOverride: renStyle
                ),
            ],
            relationships: [
                CharacterRelationshipRule(
                    id: fixedUUID(0x0018),
                    speakerCharacterID: hanaCharacterID,
                    addresseeCharacterID: renCharacterID,
                    preferredAddressForm: "Ren-senpai",
                    honorificNote: "Retain -senpai in the English (Honorifics) track."
                ),
                CharacterRelationshipRule(
                    id: fixedUUID(0x0019),
                    speakerCharacterID: renCharacterID,
                    addresseeCharacterID: hanaCharacterID,
                    preferredAddressForm: "Hana-san",
                    honorificNote: "Retain -san in the English (Honorifics) track."
                ),
            ]
        )
    }

    private static func makeGlossaryEntries() -> [ShowGlossaryEntry] {
        [
            ShowGlossaryEntry(id: fixedUUID(0x0031), term: "Hana", readingOrAlias: "花", category: "Name"),
            ShowGlossaryEntry(id: fixedUUID(0x0032), term: "Ren", readingOrAlias: "蓮", category: "Name"),
            ShowGlossaryEntry(id: fixedUUID(0x0033), term: "Green-Leaf Signal", readingOrAlias: "青葉の合図 (Aoba no Aizu)", category: "Term"),
            ShowGlossaryEntry(id: fixedUUID(0x0034), term: "Rooftop Observatory", readingOrAlias: "屋上観測所", category: "Place"),
        ]
    }

    private static func makeCues() -> [OnboardingSampleCueSpec] {
        [
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0101),
                index: 1,
                startMs: 1_200,
                endMs: 4_100,
                zone: .bottom,
                text: "Ren-senpai, the rooftop antenna is picking up a clear signal!",
                sttOriginal: "先輩、屋上のアンテナがはっきり反応してます！",
                sttRomanized: "Senpai, okujou no antena ga hakkiri hannou shitemasu!",
                sttEnglish: "Ren-senpai, the rooftop antenna is picking up a clear signal!",
                speakerLabel: "[S01]",
                rawSpeakerTag: "[S01]",
                isVerified: true
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0102),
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
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0103),
                index: 3,
                startMs: 7_200,
                endMs: 9_800,
                zone: .bottom,
                text: "Hana-san, lock the frequency for me.",
                sttOriginal: "花さん、周波数を固定してくれ。",
                sttRomanized: "Hana-san, shuuhasuu o kotei shite kure.",
                sttEnglish: "Hana-san, lock the frequency for me.",
                speakerLabel: "[S02]",
                rawSpeakerTag: "[S02]",
                isVerified: true
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0104),
                index: 4,
                startMs: 10_100,
                endMs: 12_700,
                zone: .bottom,
                engineAText: "Copy that! Starting the recording now.",
                engineBText: "Copy that! Staring the recording now.",
                text: "Copy that! Starting the recording now.",
                sttOriginal: "了解！記録を開始します。",
                sttRomanized: "Ryoukai! Kiroku o kaishi shimasu.",
                sttEnglish: "Copy that! Starting the recording now.",
                speakerLabel: "[S01]",
                rawSpeakerTag: "[S01]",
                isVerified: false,
                flagReasons: ["OCR Mismatch"],
                qaNote: "Sample flagged cue: engines disagreed on 'Starting' — click Verify or press T to approve text."
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0105),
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
            // 16_000 .. 24_800 holds the timed Romaji + Japanese Song Block ("Rooftop Signal OP").
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0106),
                index: 6,
                startMs: 25_200,
                endMs: 28_000,
                zone: .bottom,
                text: "So this is the Green-Leaf Signal.",
                sttOriginal: "これが『青葉の合図』か。",
                sttRomanized: "Kore ga 'Aoba no Aizu' ka.",
                sttEnglish: "So this is the Green-Leaf Signal.",
                speakerLabel: "[S02]",
                rawSpeakerTag: "[S02]",
                isVerified: false,
                flagReasons: ["Unknown Term"],
                qaNote: "Sample terminology cue: check the Show Glossary and attached Translator Note."
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0107),
                index: 7,
                startMs: 28_400,
                endMs: 31_200,
                zone: .bottom,
                text: "The static is clearing up fast.",
                sttOriginal: "ノイズが減って、声が届きそうです。",
                sttRomanized: "Noizu ga hette, koe ga todokisou desu.",
                sttEnglish: "The static is fading, and the voice is almost coming through.",
                speakerLabel: "[S01]",
                rawSpeakerTag: "[S01]",
                isVerified: false,
                flagReasons: ["STT Meaning Divergence"],
                qaNote: "Sample transcript check: compare OCR English against the Japanese audio transcript."
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0108),
                index: 8,
                startMs: 31_600,
                endMs: 34_500,
                zone: .bottom,
                text: "Someone is transmitting from the far tower.",
                sttOriginal: "誰かが向こうの塔から送っている。",
                sttRomanized: "Dareka ga mukou no tou kara okutte iru.",
                sttEnglish: "Someone is transmitting from the far tower.",
                speakerLabel: "[S02]",
                rawSpeakerTag: "[S02]",
                isVerified: true
            ),
            // Intentional QC cue: double space, >42 characters, and high CPS for Smart Rewrap & QC Fix-It.
            OnboardingSampleCueSpec(
                id: fixedUUID(0x0109),
                index: 9,
                startMs: 34_900,
                endMs: 36_200,
                zone: .bottom,
                text: "Wait, the backup relay on the north wing just  rebooted itself and switched channels!",
                sttOriginal: "待ってください、北棟の予備中継器が勝手に再起動してチャンネルを切り替えてます！",
                sttRomanized: "Matte kudasai, kitatou no yobi chuukeiki ga katte ni saikidou shite channeru o kirikaetemasu!",
                sttEnglish: "Wait, the backup relay on the north wing just rebooted itself and switched channels!",
                speakerLabel: "[S01]",
                rawSpeakerTag: "[S01]",
                isVerified: false,
                flagReasons: ["Fast reading speed (> 22 CPS)", "Single line exceeds 42 characters"],
                qaNote: "Sample QC cue: try Smart Rewrap and QC Fix-It on this line."
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x010A),
                index: 10,
                startMs: 36_600,
                endMs: 39_400,
                zone: .bottom,
                text: "Stay calm. Let's write down the coordinates.",
                sttOriginal: "慌てるな。座標を書き留めよう。",
                sttRomanized: "Awateru na. Zahyou o kakitomeyou.",
                sttEnglish: "Stay calm. Let's write down the coordinates.",
                speakerLabel: "[S02]",
                rawSpeakerTag: "[S02]",
                isVerified: true
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x010B),
                index: 11,
                startMs: 39_800,
                endMs: 42_800,
                zone: .bottom,
                text: "Right, Ren-senpai! Let's check the beacon again tomorrow.",
                sttOriginal: "はい、先輩！明日また合図を確認しましょう。",
                sttRomanized: "Hai, senpai! Ashita mata aizu o kakunin shimashou.",
                sttEnglish: "Right, Ren-senpai! Let's check the beacon again tomorrow.",
                speakerLabel: "[S01]",
                rawSpeakerTag: "[S01]",
                isVerified: true
            ),
            OnboardingSampleCueSpec(
                id: fixedUUID(0x010C),
                index: 12,
                startMs: 43_200,
                endMs: 46_200,
                zone: .bottom,
                text: "Agreed. Until the next rooftop signal.",
                sttOriginal: "ああ。次の屋上信号まで。",
                sttRomanized: "Aa. Tsugi no okujou shingou made.",
                sttEnglish: "Agreed. Until the next rooftop signal.",
                speakerLabel: "[S02]",
                rawSpeakerTag: "[S02]",
                isVerified: true
            ),
        ]
    }

    private static func makeSongBlock() -> ImportedKaraokeBlock {
        let scriptInfo = [
            "ScriptType: v4.00+",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "YCbCr Matrix: TV.709",
            "PlayResX: 1920",
            "PlayResY: 1080",
            "LayoutResX: 1920",
            "LayoutResY: 1080",
        ]
        // Standard macOS system fonts only; Classic Fansub placement (Romaji Top / Japanese Bottom).
        let styles = [
            "Style: OP Romaji,Helvetica Neue,48,&H00FFC85E,&H00FFFFFF,&H00141414,&H80000000,-1,0,0,0,100,100,0,0,1,2.5,1,8,40,40,36,1",
            "Style: OP Kanji,Hiragino Sans,54,&H00FFC85E,&H00FFFFFF,&H00141414,&H80000000,0,0,0,0,100,100,0,0,1,2.5,1,2,40,40,36,1",
        ]

        let sourceSpecs: [(id: UUID, startMs: Int, endMs: Int, style: String, actor: String, text: String)] = [
            (
                fixedUUID(0x0301), 16_000, 18_800, "OP Romaji", "[S01]",
                #"{\kf35}Yo{\kf35}zo{\kf40}ra {\kf30}o {\kf40}ko{\kf40}e{\kf60}te"#
            ),
            (
                fixedUUID(0x0302), 16_000, 18_800, "OP Kanji", "[S01]",
                #"{\kf35}夜|よ{\kf75}空|ぞら{\kf30}を{\kf40}越|こ{\kf40}え{\kf60}て"#
            ),
            (
                fixedUUID(0x0303), 19_000, 21_800, "OP Romaji", "[S02]",
                #"{\kf35}Hi{\kf35}ka{\kf35}ri {\kf25}ga {\kf35}ka{\kf35}ze {\kf25}o {\kf25}yo{\kf30}bu"#
            ),
            (
                fixedUUID(0x0304), 19_000, 21_800, "OP Kanji", "[S02]",
                #"{\kf105}光|ひかり{\kf25}が{\kf70}風|かぜ{\kf25}を{\kf25}呼|よ{\kf30}ぶ"#
            ),
            (
                fixedUUID(0x0305), 22_000, 24_800, "OP Romaji", "[S01] & [S02]",
                #"{\kf30}A{\kf30}shi{\kf35}ta {\kf25}e {\kf30}to{\kf30}do{\kf35}ku {\kf30}ko{\kf35}e"#
            ),
            (
                fixedUUID(0x0306), 22_000, 24_800, "OP Kanji", "[S01] & [S02]",
                #"{\kf95}明日|あした{\kf25}へ{\kf60}届|とど{\kf35}く{\kf65}声|こえ"#
            ),
        ]

        let lines = sourceSpecs.map { spec in
            ImportedKaraokeLine(
                id: spec.id,
                event: KaraokeScriptEvent(
                    isComment: true,
                    layer: 0,
                    startMs: spec.startMs,
                    endMs: spec.endMs,
                    style: spec.style,
                    actor: spec.actor,
                    effect: "karaoke",
                    text: spec.text
                ),
                rawActorTag: spec.actor
            )
        }

        // Pre-rendered clean fx events respecting PlayerRules (\an + \pos, \blur <= 10, <= 600 events/line)
        // so the Song Block is immediately previewable and passes Pre-Export QC without running Lua first.
        let effects: [KaraokeScriptEvent] = sourceSpecs.map { spec in
            let isRomaji = spec.style == "OP Romaji"
            let pos = isRomaji ? #"\an8\pos(960,56)"# : #"\an2\pos(960,1024)"#
            let fxText = "{\(pos)\\blur0.6\\fad(180,180)}" + spec.text
            return KaraokeScriptEvent(
                isComment: false,
                layer: 1,
                startMs: spec.startMs,
                endMs: spec.endMs,
                style: spec.style,
                actor: spec.actor,
                effect: "fx",
                text: fxText
            )
        }

        let templates = KaraokeTemplatePreset.sparkleTrail.templates(
            styles: ["OP Romaji", "OP Kanji"],
            primaryHex: "#5EC8FF",
            accentHex: "#FFE08A"
        )

        var block = ImportedKaraokeBlock(
            id: songBlockID,
            name: songBlockName,
            section: .op,
            scriptInfo: scriptInfo,
            styles: styles,
            templates: templates,
            lines: lines,
            effects: effects,
            mutedLayers: [],
            needsReapply: false
        )
        block.beatGrid = KaraokeBeatGrid(bpm: 120, offsetMs: 16_000, subdivision: 1)
        return block
    }

    private static func makeKaraokeState(songBlock: ImportedKaraokeBlock) -> ZGMFXKaraokeState {
        let rawLyrics = """
        夜空(よぞら)を越えて
        光(ひかり)が風(かぜ)を呼ぶ
        明日(あした)へ届く声
        """
        let rawTranslation = """
        Crossing the night sky
        Light calls out to the wind
        A voice reaching toward tomorrow
        """

        let line1 = KaraokeLine(
            index: 0,
            sourceIndex: 0,
            stanza: 0,
            startMs: 16_000,
            endMs: 18_800,
            text: "夜空(よぞら)を越えて",
            japanese: "夜空を越えて",
            romaji: "Yozora o koete",
            translation: "Crossing the night sky",
            syllables: [
                KaraokeSyllable(text: "よ", romaji: "yo", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "ぞ", romaji: "zo", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "ら", romaji: "ra", moraCount: 1, durationCs: 40, rubyIndex: 0),
                KaraokeSyllable(text: "を", romaji: "o", moraCount: 1, durationCs: 30, spaceBefore: true),
                KaraokeSyllable(text: "こ", romaji: "ko", moraCount: 1, durationCs: 40, rubyIndex: 1, spaceBefore: true),
                KaraokeSyllable(text: "え", romaji: "e", moraCount: 1, durationCs: 40),
                KaraokeSyllable(text: "て", romaji: "te", moraCount: 1, durationCs: 60),
            ],
            rubySpans: [
                KaraokeRubySpan(base: "夜空", reading: "よぞら", kind: .ruby, firstSyllable: 0, syllableCount: 3),
                KaraokeRubySpan(base: "越", reading: "こ", kind: .reading, firstSyllable: 4, syllableCount: 1),
            ],
            timingSource: .provided
        )

        let line2 = KaraokeLine(
            index: 1,
            sourceIndex: 1,
            stanza: 0,
            startMs: 19_000,
            endMs: 21_800,
            text: "光(ひかり)が風(かぜ)を呼ぶ",
            japanese: "光が風を呼ぶ",
            romaji: "Hikari ga kaze o yobu",
            translation: "Light calls out to the wind",
            syllables: [
                KaraokeSyllable(text: "ひ", romaji: "hi", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "か", romaji: "ka", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "り", romaji: "ri", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "が", romaji: "ga", moraCount: 1, durationCs: 25, spaceBefore: true),
                KaraokeSyllable(text: "か", romaji: "ka", moraCount: 1, durationCs: 35, rubyIndex: 1, spaceBefore: true),
                KaraokeSyllable(text: "ぜ", romaji: "ze", moraCount: 1, durationCs: 35, rubyIndex: 1),
                KaraokeSyllable(text: "を", romaji: "o", moraCount: 1, durationCs: 25, spaceBefore: true),
                KaraokeSyllable(text: "よ", romaji: "yo", moraCount: 1, durationCs: 25, rubyIndex: 2, spaceBefore: true),
                KaraokeSyllable(text: "ぶ", romaji: "bu", moraCount: 1, durationCs: 30),
            ],
            rubySpans: [
                KaraokeRubySpan(base: "光", reading: "ひかり", kind: .ruby, firstSyllable: 0, syllableCount: 3),
                KaraokeRubySpan(base: "風", reading: "かぜ", kind: .ruby, firstSyllable: 4, syllableCount: 2),
                KaraokeRubySpan(base: "呼", reading: "よ", kind: .reading, firstSyllable: 7, syllableCount: 1),
            ],
            timingSource: .provided
        )

        let line3 = KaraokeLine(
            index: 2,
            sourceIndex: 2,
            stanza: 0,
            startMs: 22_000,
            endMs: 24_800,
            text: "明日(あした)へ届く声",
            japanese: "明日へ届く声",
            romaji: "Ashita e todoku koe",
            translation: "A voice reaching toward tomorrow",
            syllables: [
                KaraokeSyllable(text: "あ", romaji: "a", moraCount: 1, durationCs: 30, rubyIndex: 0),
                KaraokeSyllable(text: "し", romaji: "shi", moraCount: 1, durationCs: 30, rubyIndex: 0),
                KaraokeSyllable(text: "た", romaji: "ta", moraCount: 1, durationCs: 35, rubyIndex: 0),
                KaraokeSyllable(text: "へ", romaji: "e", moraCount: 1, durationCs: 25, spaceBefore: true),
                KaraokeSyllable(text: "と", romaji: "to", moraCount: 1, durationCs: 30, rubyIndex: 1, spaceBefore: true),
                KaraokeSyllable(text: "ど", romaji: "do", moraCount: 1, durationCs: 30, rubyIndex: 1),
                KaraokeSyllable(text: "く", romaji: "ku", moraCount: 1, durationCs: 35),
                KaraokeSyllable(text: "こ", romaji: "ko", moraCount: 1, durationCs: 30, rubyIndex: 2, spaceBefore: true),
                KaraokeSyllable(text: "え", romaji: "e", moraCount: 1, durationCs: 35, rubyIndex: 2),
            ],
            rubySpans: [
                KaraokeRubySpan(base: "明日", reading: "あした", kind: .ruby, firstSyllable: 0, syllableCount: 3),
                KaraokeRubySpan(base: "届", reading: "とど", kind: .reading, firstSyllable: 4, syllableCount: 2),
                KaraokeRubySpan(base: "声", reading: "こえ", kind: .reading, firstSyllable: 7, syllableCount: 2),
            ],
            timingSource: .provided
        )

        let document = KaraokeDocument(
            requestedCutMode: .tvSize,
            detectedCutMode: .tvSize,
            resolvedCutMode: .tvSize,
            lyricsCoverage: .tvSize,
            detectionConfidence: 1.0,
            detectionReason: "Bundled CC0 onboarding sample song block",
            songStartMs: 16_000,
            songEndMs: 24_800,
            sourceLineCount: 3,
            selectedLineIndices: [0, 1, 2],
            asrAnchoredLineCount: 3,
            romanizationBackend: "modified-hepburn-cc0",
            warnings: [],
            lines: [line1, line2, line3]
        )

        var renderConfig = KaraokeRenderConfig()
        renderConfig.layout = .classicFansub
        renderConfig.tagStyle = .kf
        renderConfig.videoWidth = 1920
        renderConfig.videoHeight = 1080
        renderConfig.romajiFontName = "Helvetica Neue"
        renderConfig.japaneseFontName = "Hiragino Sans"
        renderConfig.title = songBlockName

        return ZGMFXKaraokeState(
            rawLyrics: rawLyrics,
            rawTranslation: rawTranslation,
            requestedCutMode: .tvSize,
            songStartMs: 16_000,
            songEndMs: 24_800,
            renderConfig: renderConfig,
            document: document,
            importedBlocks: [songBlock],
            beatGrid: songBlock.beatGrid
        )
    }
}
