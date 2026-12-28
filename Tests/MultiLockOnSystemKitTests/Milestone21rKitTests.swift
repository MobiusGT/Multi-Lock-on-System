import CoreGraphics
import CoreText
import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("Milestone 21r (S-182) Stage 1 Vision OCR Accuracy & Speedups (Kit)")
struct Milestone21rKitTests {
    // MARK: - 1. Confirmed customWords & Zero Stage 1 Cache Churn

    @Test("customWords extracts only confirmed glossary & character terms, excludes noise & unconfirmed rules, and caps cleanly")
    func customWordsExtractsOnlyConfirmedTermsAndSkipsNoiseAndUnconfirmed() {
        let characterSheet = ShowCharacterSheet(characters: [
            CharacterSheetEntry(
                canonicalName: "Yohko Mano",
                aliases: ["Yohko", "Hunter 108", "   ", "*"],
                japaneseName: "真野妖子"
            ),
            CharacterSheetEntry(
                canonicalName: "Azusa Kanzaki",
                aliases: ["Azusa"]
            ),
        ])
        let unconfirmedMemory = OCRCorrectionMemory(
            rules: [
                OCRCorrectionRule(pattern: "Ychko", replacement: "UnconfirmedGuessName", isUserConfirmed: false),
                OCRCorrectionRule(pattern: "Azuza", replacement: "AlsoNeverIncluded", isUserConfirmed: true),
            ],
            observations: [
                OCRCorrectionObservation(pattern: "foo", replacement: "PendingObsName", kind: .singleWord, scope: .unscoped, count: 1),
            ]
        )
        let snapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [
                ShowGlossaryEntry(term: "Hakuhoin", readingOrAlias: "Hakuhoin-ryu, Long explanatory note describing the school across many words", category: "Organization"),
                ShowGlossaryEntry(term: "hakuhoin", readingOrAlias: "", category: "Organization"), // case-insensitive duplicate
                ShowGlossaryEntry(term: "   ", readingOrAlias: "", category: "Term"),             // blank
                ShowGlossaryEntry(term: "x", readingOrAlias: "", category: "Term"),               // single Latin noise
                ShowGlossaryEntry(term: "{\\i1}StyledTag", readingOrAlias: "", category: "Term"), // ASS tag noise
                ShowGlossaryEntry(term: "---", readingOrAlias: "", category: "Term"),             // punctuation noise
                ShowGlossaryEntry(term: "Madoka", readingOrAlias: "Mado", category: "Name"),
            ],
            characterSheet: characterSheet,
            ocrCorrectionMemory: unconfirmedMemory
        )

        let words = Stage1VisionSupport.buildCustomWords(from: snapshot)
        #expect(words.contains("Hakuhoin"))
        #expect(words.contains("Madoka"))
        #expect(words.contains("Yohko Mano"))
        #expect(words.contains("Yohko"))
        #expect(words.contains("Hunter 108"))
        #expect(words.contains("真野妖子"))
        #expect(words.contains("Azusa Kanzaki"))
        #expect(words.contains("Azusa"))
        #expect(words.contains("Hakuhoin-ryu"))
        #expect(words.contains("Mado"))

        // Deduplicated case-insensitively
        #expect(words.filter { $0.lowercased() == "hakuhoin" }.count == 1)
        // Strips empty, single-letter, punctuation, ASS tags, prose notes
        #expect(!words.contains("x"))
        #expect(!words.contains("---"))
        #expect(!words.contains("*"))
        #expect(!words.contains { $0.contains("{\\") })
        #expect(!words.contains { $0.contains("explanatory note") })
        // NEVER pulls unconfirmed S-163 / OCRCorrectionMemory guesses
        #expect(!words.contains("UnconfirmedGuessName"))
        #expect(!words.contains("AlsoNeverIncluded"))
        #expect(!words.contains("PendingObsName"))

        // Clean deterministic cap
        let capped = Stage1VisionSupport.buildCustomWords(from: snapshot, maxWords: 3)
        #expect(capped.count == 3)
        #expect(capped[0] == "Hakuhoin")
    }

    @Test("Editing Show Glossary or Character Sheet NEVER changes Stage 1 cache fingerprint")
    func customWordsAndGlossaryEditsNeverChangeStage1CacheFingerprint() {
        let basePreset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Yohko")]
        )
        let editedPreset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [
                ShowGlossaryEntry(term: "Yohko"),
                ShowGlossaryEntry(term: "Hakuhoin"),
                ShowGlossaryEntry(term: "Celestial Being"),
            ],
            characterSheet: ShowCharacterSheet(characters: [
                CharacterSheetEntry(canonicalName: "Setsuna F. Seiei", aliases: ["Setsuna"])
            ])
        )
        let engines = EngineConfiguration()
        let fpBase = StageCacheManager.computeFingerprints(inputs: StageCacheInputs(
            sourcePath: "/tmp/ep01.mkv", videoWidth: 1920, videoHeight: 1080,
            durationSeconds: 1440, selectedAudioTrackIndex: 0, preset: basePreset, engines: engines
        ))
        let fpEdited = StageCacheManager.computeFingerprints(inputs: StageCacheInputs(
            sourcePath: "/tmp/ep01.mkv", videoWidth: 1920, videoHeight: 1080,
            durationSeconds: 1440, selectedAudioTrackIndex: 0, preset: editedPreset, engines: engines
        ))

        // CRITICAL: Stage 1 fingerprint must be 100% invariant to glossary & character sheet edits!
        #expect(fpBase.stage1 == fpEdited.stage1)
        // Downstream Stage 2 / 2.5 / 3.5 still invalidate on glossary edits as designed.
        #expect(fpBase.stage2 != fpEdited.stage2)
        #expect(fpBase.stage25 != fpEdited.stage25)
        #expect(fpBase.stage35 != fpEdited.stage35)
    }

    // MARK: - 2. Decoupled Subtitle OCR Language, Bitmap Track Language & Sign Scan Alignment

    @Test("Subtitle OCR Language decouples English hardsubs from jpn audio, updates Stage 1 fingerprint, and routes Bitmap & SignScan languages")
    func subtitleOCRLanguageDecouplingFingerprintBitmapAndSignScan() {
        // Hardsubs with jpn audio + nil/auto OCR language MUST NOT force ja-JP!
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: nil) == ["en-US"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .auto) == ["en-US"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .englishLatin) == ["en-US"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .japanese) == ["ja-JP"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .bilingualEnJa) == ["en-US", "ja-JP"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .chineseSimplified) == ["zh-Hans"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .chineseTraditional) == ["zh-Hant"])
        #expect(Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: .korean) == ["ko-KR"])

        // Stage 1 cache fingerprint includes ONLY explicit OCR language; nil == .auto (zero migration churn).
        func stage1FP(sourceLang: String, ocrLang: SubtitleOCRLanguage?) -> String {
            let preset = ShowPresetSnapshot(
                sourceLanguage: sourceLang,
                bottomZone: .defaultBottomZone,
                hasTopZone: false,
                topZone: .defaultTopZone,
                exclusionMasks: [],
                styleSampleFilenames: [],
                timingRules: .default,
                glossaryEntries: [],
                subtitleOCRLanguage: ocrLang
            )
            return StageCacheManager.computeFingerprints(inputs: StageCacheInputs(
                sourcePath: "/tmp/ep01.mkv", videoWidth: 1920, videoHeight: 1080,
                durationSeconds: 1440, selectedAudioTrackIndex: 0, preset: preset, engines: EngineConfiguration()
            )).stage1
        }
        let fpNil = stage1FP(sourceLang: "jpn", ocrLang: nil)
        let fpAuto = stage1FP(sourceLang: "jpn", ocrLang: .auto)
        let fpEngAudio = stage1FP(sourceLang: "eng", ocrLang: nil)
        let fpJa = stage1FP(sourceLang: "jpn", ocrLang: .japanese)
        let fpBilingual = stage1FP(sourceLang: "jpn", ocrLang: .bilingualEnJa)

        #expect(fpNil == fpAuto)
        #expect(fpNil == fpEngAudio) // Changing audio sourceLanguage alone does not churn Stage 1
        #expect(fpNil != fpJa)
        #expect(fpJa != fpBilingual)

        // Bitmap subtitle track language routing (no longer hardcoded to en-US)
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "jpn", presetOCRLanguage: nil) == ["ja-JP"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "zho", presetOCRLanguage: nil) == ["zh-Hans", "zh-Hant"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "zh-Hant", presetOCRLanguage: nil) == ["zh-Hant"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "kor", presetOCRLanguage: nil) == ["ko-KR"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "fra", presetOCRLanguage: nil) == ["fr-FR"])
        // Undetermined / missing track falls back to preset OCR language, then en-US
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: "und", presetOCRLanguage: .japanese) == ["ja-JP"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: nil, trackLabel: "Sub 2 — Korean (kor), PGS", presetOCRLanguage: nil) == ["ko-KR"])
        #expect(Stage1VisionSupport.bitmapVisionLanguages(trackLanguage: nil, trackLabel: nil, presetOCRLanguage: nil) == ["en-US"])

        // Sign scan alignment with stage1TypesetScriptFilter
        #expect(Stage1VisionSupport.signScanVisionLanguages(scriptFilter: .latinOnly, presetOCRLanguage: nil, sourceLanguage: "jpn") == ["en-US"])
        #expect(Stage1VisionSupport.signScanVisionLanguages(scriptFilter: .latinOnly, presetOCRLanguage: .spanish, sourceLanguage: "jpn") == ["es-ES"])
        #expect(Stage1VisionSupport.signScanVisionLanguages(scriptFilter: .cjkOnly, presetOCRLanguage: nil, sourceLanguage: "jpn") == ["ja-JP"])
        #expect(Stage1VisionSupport.signScanVisionLanguages(scriptFilter: .cjkOnly, presetOCRLanguage: .korean, sourceLanguage: "jpn") == ["ko-KR"])
        #expect(Stage1VisionSupport.signScanVisionLanguages(scriptFilter: .anyScript, presetOCRLanguage: nil, sourceLanguage: "jpn") == ["en-US", "ja-JP"])
    }

    // MARK: - 3. Row-Overlap Line Grouping

    @Test("Row-overlap grouping merges same-row italic/dash fragments with space and splits tightly spaced rows with newline")
    func rowOverlapGroupingMergesSameRowAndSplitsDistinctRows() {
        // Wide italic / em-dash split on the same visual row (out-of-order input + small vertical jitter)
        let sameRowFragments: [RecognizedSubtitleLine] = [
            RecognizedSubtitleLine(text: "run!", confidence: 0.92, box: NormalizedTextBox(x: 0.62, y: 0.43, width: 0.16, height: 0.14)),
            RecognizedSubtitleLine(text: "Wait", confidence: 0.95, box: NormalizedTextBox(x: 0.18, y: 0.41, width: 0.20, height: 0.14)),
            RecognizedSubtitleLine(text: "—", confidence: 0.88, box: NormalizedTextBox(x: 0.40, y: 0.47, width: 0.05, height: 0.03)),
            RecognizedSubtitleLine(text: "don't", confidence: 0.90, box: NormalizedTextBox(x: 0.47, y: 0.42, width: 0.13, height: 0.14)),
        ]
        #expect(Stage1VisionSupport.joinGroupedRows(sameRowFragments) == "Wait — don't run!")

        // Tightly spaced 3-line crop where adjacent midY diff is 0.065 (< old fixed 0.08 threshold!)
        let tightMultiLine: [RecognizedSubtitleLine] = [
            RecognizedSubtitleLine(text: "Line one", confidence: 0.94, box: NormalizedTextBox(x: 0.25, y: 0.10, width: 0.50, height: 0.055)),
            RecognizedSubtitleLine(text: "Line two", confidence: 0.93, box: NormalizedTextBox(x: 0.25, y: 0.165, width: 0.50, height: 0.055)),
            RecognizedSubtitleLine(text: "part A", confidence: 0.91, box: NormalizedTextBox(x: 0.20, y: 0.23, width: 0.25, height: 0.055)),
            RecognizedSubtitleLine(text: "part B", confidence: 0.90, box: NormalizedTextBox(x: 0.52, y: 0.232, width: 0.25, height: 0.055)),
        ]
        #expect(Stage1VisionSupport.joinGroupedRows(tightMultiLine) == "Line one\nLine two\npart A part B")

        // Slight descender/ascender overlap (25% <= 50% threshold) stays separate rows
        let rowA = NormalizedTextBox(x: 0.1, y: 0.10, width: 0.8, height: 0.20)
        let rowB = NormalizedTextBox(x: 0.1, y: 0.25, width: 0.8, height: 0.20) // overlap = 0.05 = 0.25 * 0.20
        #expect(!Stage1VisionSupport.sharesVerticalRow(rowA, rowB))
        let rowASame = NormalizedTextBox(x: 0.5, y: 0.14, width: 0.4, height: 0.20) // overlap = 0.16 = 0.80 * 0.20
        #expect(Stage1VisionSupport.sharesVerticalRow(rowA, rowASame))
    }

    // MARK: - 4. Crop Padding, Bitmap Matte/Upscale & Adaptive minimumTextHeight

    @Test("Crop padding replicates edges and remaps normalized textBoxes accurately back to unpadded coordinates")
    func cropPaddingRemapsBoxesAndMatteUpscalesAndAdaptiveMinHeight() throws {
        // 1. Hardsub edge-replicated padding & box remapping
        let origW = 200, origH = 100
        let ctx = try #require(CGContext(
            data: nil, width: origW, height: origH, bitsPerComponent: 8, bytesPerRow: origW * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: origW, height: origH))
        let hardsubImg = try #require(ctx.makeImage())

        let prep = Stage1VisionSupport.prepareHardsubForVision(hardsubImg, padPx: 24)
        // origH = 100 < 180 -> 2x upscale (400x200) + 24 px padding on all 4 sides = 448x248
        #expect(prep.transform.scale == 2)
        #expect(prep.image.width == 448)
        #expect(prep.image.height == 248)

        // Remap an edge-touching box at the exact left/top inner border of the padded image -> maps back to (0, 0)!
        let offsetX = 24.0 / 448.0
        let offsetY = 24.0 / 248.0
        let innerFracW = 400.0 / 448.0
        let innerFracH = 200.0 / 248.0
        let paddedEdgeBox = NormalizedTextBox(
            x: offsetX,
            y: offsetY,
            width: 0.25 * innerFracW,
            height: 0.40 * innerFracH
        )
        let unpadded = prep.transform.unpad(paddedBox: paddedEdgeBox)
        #expect(abs(unpadded.x - 0.0) < 1e-6)
        #expect(abs(unpadded.y - 0.0) < 1e-6)
        #expect(abs(unpadded.width - 0.25) < 1e-6)
        #expect(abs(unpadded.height - 0.40) < 1e-6)

        // Verify EdgeClipDetector still catches left & top touches on the remapped unpadded box
        let clipReport = EdgeClipDetector.detectClippedEdges(
            textBoxes: [unpadded],
            activeZone: NormalizedRect(x: 0.1, y: 0.7, width: 0.8, height: 0.2),
            exclusionMasks: []
        )
        #expect(clipReport.touchedEdges.contains(.left))
        #expect(clipReport.touchedEdges.contains(.top))

        // 2. Transparent bitmap PNGs: bright text gets dark matte, dark text gets light matte, height < 200 gets 2x upscale + padding
        func makeTransparentBitmap(width: Int, height: Int, glyphGray: CGFloat) throws -> CGImage {
            let bCtx = try #require(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            bCtx.clear(CGRect(x: 0, y: 0, width: width, height: height))
            bCtx.setFillColor(CGColor(srgbRed: glyphGray, green: glyphGray, blue: glyphGray, alpha: 1.0))
            bCtx.fill(CGRect(x: 20, y: 15, width: width - 40, height: height - 30))
            return try #require(bCtx.makeImage())
        }

        let whiteGlyphBitmap = try makeTransparentBitmap(width: 180, height: 80, glyphGray: 0.95)
        let whitePrep = Stage1VisionSupport.prepareBitmapForVision(whiteGlyphBitmap, padPx: 24)
        #expect(whitePrep.matteGray == 24) // dark charcoal matte behind white text
        #expect(whitePrep.transform.scale == 2)
        #expect(whitePrep.image.width == 180 * 2 + 48)
        #expect(whitePrep.image.height == 80 * 2 + 48)

        let darkGlyphBitmap = try makeTransparentBitmap(width: 180, height: 80, glyphGray: 0.08)
        let darkPrep = Stage1VisionSupport.prepareBitmapForVision(darkGlyphBitmap, padPx: 24)
        #expect(darkPrep.matteGray == 235) // clean light matte behind dark text

        let tallBitmap = try makeTransparentBitmap(width: 600, height: 240, glyphGray: 0.95)
        let tallPrep = Stage1VisionSupport.prepareBitmapForVision(tallBitmap, padPx: 24)
        #expect(tallPrep.transform.scale == 1) // >= 200 px does not 2x upscale
        #expect(tallPrep.image.width == 648)
        #expect(tallPrep.image.height == 288)

        // 3. Adaptive minimumTextHeight scales cleanly across short & tall crops
        let shortMinH = Stage1VisionSupport.adaptiveMinimumTextHeight(originalCropHeight: 120, paddedVisionHeight: 288, scale: 2)
        let tallMinH = Stage1VisionSupport.adaptiveMinimumTextHeight(originalCropHeight: 600, paddedVisionHeight: 648, scale: 1)
        let fullHDMinH = Stage1VisionSupport.adaptiveMinimumTextHeight(originalCropHeight: 1080, paddedVisionHeight: 1128, scale: 1)
        #expect(shortMinH > tallMinH)
        #expect(tallMinH < 0.025) // Old fixed 0.04 dropped 18-24 px subtitles in 600 px tall zones
        #expect(fullHDMinH >= 0.008 && fullHDMinH < 0.015)
    }

    // MARK: - 5. topCandidates(3) Reranking, Conditional Contrast & Accelerate Full-Buffer Diff

    @Test("topCandidates(3) reranker prefers confirmed glossary and lower-noise candidates deterministically")
    func topCandidatesRerankerPrefersGlossaryAndLowerNoise() {
        let glossary = ["Yohko", "Hakuhoin", "Celestial Being"]

        // High-confidence clean top-1 keeps candidate 0 without overriding
        let confident = Stage1VisionSupport.selectBestCandidate(
            from: [
                VisionTextCandidate(text: "We leave at dawn.", confidence: 0.94),
                VisionTextCandidate(text: "We leave at dusk.", confidence: 0.80),
            ],
            confirmedTerms: glossary
        )
        #expect(confident?.text == "We leave at dawn.")

        // Uncertain top-1 (< 0.85) with confirmed glossary match in candidate 2 prefers glossary match
        let glossaryWin = Stage1VisionSupport.selectBestCandidate(
            from: [
                VisionTextCandidate(text: "Ychko is waiting.", confidence: 0.78),
                VisionTextCandidate(text: "Yohko is waiting.", confidence: 0.72),
                VisionTextCandidate(text: "Yolko is waiting.", confidence: 0.68),
            ],
            confirmedTerms: glossary
        )
        #expect(glossaryWin?.text == "Yohko is waiting.")

        // Doubtful word in top-1 (misread word "r00m" even with confidence >= 0.85) picks cleaner candidate 2
        let lowerNoiseWin = Stage1VisionSupport.selectBestCandidate(
            from: [
                VisionTextCandidate(text: "Enter the r00m now.", confidence: 0.88),
                VisionTextCandidate(text: "Enter the room now.", confidence: 0.74),
            ],
            confirmedTerms: glossary
        )
        #expect(lowerNoiseWin?.text == "Enter the room now.")

        // Deterministic tie-breaking keeps earlier rank on identical quality + confidence
        let tie = Stage1VisionSupport.selectBestCandidate(
            from: [
                VisionTextCandidate(text: "First option", confidence: 0.75),
                VisionTextCandidate(text: "Second option", confidence: 0.75),
            ],
            confirmedTerms: []
        )
        #expect(tie?.text == "First option")

        // Conditional contrast 2nd-pass gate skips clean high-confidence reads and triggers on empty/low-conf/doubtful
        #expect(!Stage1VisionSupport.shouldRunContrastSecondPass(text: "We have to go now.", confidence: 0.91, confirmedTerms: glossary))
        #expect(Stage1VisionSupport.shouldRunContrastSecondPass(text: "", confidence: 0.0, confirmedTerms: glossary))
        #expect(Stage1VisionSupport.shouldRunContrastSecondPass(text: "We have to go now.", confidence: 0.62, confirmedTerms: glossary))
        #expect(Stage1VisionSupport.shouldRunContrastSecondPass(text: "Enter the r00m", confidence: 0.88, confirmedTerms: glossary))
        #expect(Stage1VisionSupport.shouldRunContrastSecondPass(text: "Ychko ran away.", confidence: 0.88, confirmedTerms: glossary))
    }

    @Test("Accelerate full-buffer areFramesNearlyIdentical catches a tiny 4x4 punctuation change between old stride samples")
    func accelerateFrameDiffCatchesTiny4x4PunctuationChange() {
        // 1920x172 RGBA crop (330,240 pixels -> old pixelStep = 40 pixels!)
        let width = 1_920, height = 172
        let byteCount = width * height * 4
        let base = Data(repeating: 32, count: byteCount)
        var withDot = base

        // Paint a tiny 4x4 white punctuation mark at x = 13..16, y = 1 (entirely between stride-40 samples)
        withDot.withUnsafeMutableBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 1..<5 {
                for x in 13..<17 {
                    let o = (y * width + x) * 4
                    ptr[o] = 245
                    ptr[o + 1] = 245
                    ptr[o + 2] = 245
                    ptr[o + 3] = 255
                }
            }
        }

        // Identical buffers -> true
        #expect(Stage1VisionSupport.areFramesNearlyIdentical(base, base))
        // Tiny 4x4 punctuation dot -> MUST return false!
        #expect(!Stage1VisionSupport.areFramesNearlyIdentical(base, withDot))

        // Uniform minor compression jitter (±1) -> true
        var jitter = base
        jitter.withUnsafeMutableBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for idx in stride(from: 0, to: byteCount, by: 4) {
                ptr[idx] = 33
                ptr[idx + 1] = 31
            }
        }
        #expect(Stage1VisionSupport.areFramesNearlyIdentical(base, jitter))
    }

    // MARK: - 6. Cue-Bracket Ranges, Dual-Zone Stack Slicing & Batched FFmpeg Args

    @Test("Cue-bracket ranges merge nearby cues, dual-zone layout slices uneven widths pixel-accurately, and batched FFmpeg uses single -ss before -i")
    func cueBracketsDualZoneSlicingAndBatchedFFmpegArgs() {
        // 1. Cue-bracket ranges skip silent gaps and merge adjacent cues
        let cues: [ClusteredCue] = [
            ClusteredCue(startMs: 10_000, endMs: 12_000, startBracketLowMs: 9_750, endBracketHighMs: 12_250, representativeText: "A", confidence: 0.9, sampleTimestampsMs: [10_000, 11_000, 12_000]),
            ClusteredCue(startMs: 15_000, endMs: 17_000, startBracketLowMs: 14_750, endBracketHighMs: 17_250, representativeText: "B", confidence: 0.9, sampleTimestampsMs: [15_000, 16_000, 17_000]),
            ClusteredCue(startMs: 95_000, endMs: 98_000, startBracketLowMs: 94_750, endBracketHighMs: 98_250, representativeText: "C", confidence: 0.9, sampleTimestampsMs: [95_000, 97_000, 98_000]),
        ]
        let ranges = FFmpegStage1Pipeline.cueTimingBracketRanges(for: cues, maxDurationMs: 120_000)
        #expect(ranges.count == 2)
        #expect(ranges[0].lowerBound == 6_250 && ranges[0].upperBound == 20_750)
        #expect(ranges[1].lowerBound == 91_250 && ranges[1].upperBound == 101_750)

        let lumaArgs = FFmpegStage1Pipeline.lumaStreamArguments(
            videoPath: "/tmp/video.mkv", zone: .defaultBottomZone, exclusionMasks: [],
            codedWidth: 1920, codedHeight: 1080, frameRate: 23.976, ranges: ranges
        )
        let vfIndex = lumaArgs.firstIndex(of: "-vf")
        #expect(vfIndex != nil)
        let vf = vfIndex.map { lumaArgs[$0 + 1] } ?? ""
        #expect(vf.contains("between(t,6.250,20.750)"))
        #expect(vf.contains("between(t,91.250,101.750)"))
        #expect(vf.contains("trim=end=101.751"))

        // 2. Dual-zone uneven-width stack slicing (RGBA & Luma)
        let layout = FFmpegStage1Pipeline.DualZoneStackLayout(bottomWidth: 16, bottomHeight: 4, topWidth: 10, topHeight: 3)
        #expect(layout.stackWidth == 16 && layout.stackHeight == 7)

        var stackedRGBA = [UInt8](repeating: 0, count: layout.rgbaBytesPerFrame)
        for row in 0..<4 {
            for col in 0..<16 {
                let o = (row * 16 + col) * 4
                stackedRGBA[o] = UInt8(row * 16 + col)
                stackedRGBA[o + 1] = 100
                stackedRGBA[o + 2] = 200
                stackedRGBA[o + 3] = 255
            }
        }
        for row in 0..<3 {
            for col in 0..<10 {
                let o = ((4 + row) * 16 + col) * 4
                stackedRGBA[o] = UInt8(200 + row * 10 + col)
                stackedRGBA[o + 1] = 50
                stackedRGBA[o + 2] = 75
                stackedRGBA[o + 3] = 255
            }
        }
        let slicedRGBA = layout.sliceRGBA(Data(stackedRGBA))
        #expect(slicedRGBA.bottom.count == 16 * 4 * 4)
        #expect(slicedRGBA.top.count == 10 * 3 * 4)
        #expect(slicedRGBA.bottom[(2 * 16 + 5) * 4] == UInt8(2 * 16 + 5))
        #expect(slicedRGBA.top[(1 * 10 + 7) * 4] == UInt8(200 + 1 * 10 + 7))

        var stackedLuma = [UInt8](repeating: 0, count: layout.lumaBytesPerFrame)
        for row in 0..<4 { for col in 0..<16 { stackedLuma[row * 16 + col] = UInt8(row * 16 + col) } }
        for row in 0..<3 { for col in 0..<10 { stackedLuma[(4 + row) * 16 + col] = UInt8(150 + row * 10 + col) } }
        let slicedLuma = layout.sliceLuma(stackedLuma)
        #expect(slicedLuma.bottom.count == 64 && slicedLuma.top.count == 30)
        #expect(slicedLuma.bottom[3 * 16 + 9] == UInt8(3 * 16 + 9))
        #expect(slicedLuma.top[2 * 10 + 4] == UInt8(150 + 2 * 10 + 4))

        let dualScan = FFmpegStage1Pipeline.dualZoneStreamArguments(
            videoPath: "/tmp/ep.mkv", bottomZone: .defaultBottomZone, topZone: .defaultTopZone,
            exclusionMasks: [.defaultExclusionMask], codedWidth: 1920, codedHeight: 1080
        )
        let fc = dualScan.arguments.firstIndex(of: "-filter_complex").map { dualScan.arguments[$0 + 1] } ?? ""
        #expect(fc.contains("drawbox=") && fc.contains("split=2[mls_b][mls_t]") && fc.contains("vstack=inputs=2"))

        // 3. Batched crop extraction args: single -ss before each -i, never double -ss
        let specs = [
            FFmpegStage1Pipeline.BatchedCropExtractionSpec(cueIndex: 0, startSeconds: 1.5, durationSeconds: 2.0, sampleFPS: 2.0, maxFrames: 5, outputPath: "/tmp/c0.rgba"),
            FFmpegStage1Pipeline.BatchedCropExtractionSpec(cueIndex: 1, startSeconds: 12.0, durationSeconds: 1.5, sampleFPS: 2.5, maxFrames: 5, outputPath: "/tmp/c1.rgba"),
            FFmpegStage1Pipeline.BatchedCropExtractionSpec(cueIndex: 2, startSeconds: 30.0, durationSeconds: 0.1, sampleFPS: nil, maxFrames: 1, outputPath: "/tmp/c2.rgba"),
        ]
        let batchArgs = FFmpegStage1Pipeline.batchedCroppedFrameArguments(
            videoPath: "/tmp/ep.mkv", specs: specs, zone: .defaultBottomZone, exclusionMasks: [],
            codedWidth: 1920, codedHeight: 1080, useVideoToolbox: true
        )
        #expect(batchArgs.count(where: { $0 == "-ss" }) == 3)
        #expect(batchArgs.count(where: { $0 == "-i" }) == 3)
        #expect(batchArgs.contains("-progress"))
        // Every -ss immediately precedes -i (single -ss before -i)
        for idx in batchArgs.indices where batchArgs[idx] == "-ss" {
            #expect(batchArgs.indices.contains(idx + 2) && batchArgs[idx + 2] == "-i")
        }
    }

    // MARK: - 7. Legacy .stts / .zgmfx / Snapshot Migration

    @Test("Legacy ShowPresetSnapshot, ArchivedShowPreset, and ZGMFXPreset decode cleanly with nil default OCR language")
    func legacyMigrationDecodesWithNilOCRLanguage() throws {
        // Legacy ShowPresetSnapshot JSON without `subtitleOCRLanguage`
        let legacySnapshotJSON = Data(#"""
        {
          "sourceLanguage": "jpn",
          "bottomZone": {"x": 0.08, "y": 0.78, "width": 0.84, "height": 0.16},
          "hasTopZone": false,
          "topZone": {"x": 0.15, "y": 0.04, "width": 0.66, "height": 0.12},
          "exclusionMasks": [],
          "styleSampleFilenames": [],
          "timingRules": {"minDisplayDurationMs": 800, "mergeGapThresholdMs": 150, "fixDroppedSpaces": true, "fixILLSwaps": true, "resolveOverlaps": true},
          "glossaryEntries": []
        }
        """#.utf8)
        let decodedSnap = try JSONDecoder().decode(ShowPresetSnapshot.self, from: legacySnapshotJSON)
        #expect(decodedSnap.subtitleOCRLanguage == nil)

        // Round-trip explicit OCR language
        var withLang = decodedSnap
        withLang.subtitleOCRLanguage = .bilingualEnJa
        let encoded = try JSONEncoder().encode(withLang)
        let roundTripped = try JSONDecoder().decode(ShowPresetSnapshot.self, from: encoded)
        #expect(roundTripped.subtitleOCRLanguage == .bilingualEnJa)

        // Legacy ArchivedShowPreset JSON without `subtitleOCRLanguage`
        let legacyArchive = ArchivedShowPreset(uid: UUID(), name: "Legacy Show", sourceLanguage: "jpn")
        let archiveData = try JSONEncoder().encode(legacyArchive)
        let decodedArchive = try JSONDecoder().decode(ArchivedShowPreset.self, from: archiveData)
        #expect(decodedArchive.subtitleOCRLanguage == nil)

        // Legacy ZGMFXPreset JSON without `subtitleOCRLanguage`
        let zgmfx = ZGMFXPreset(name: "Legacy Bundle", honorificsPolicy: .flagMismatches, snapshot: decodedSnap)
        let zgmfxData = try JSONEncoder().encode(zgmfx)
        let decodedZgmfx = try JSONDecoder().decode(ZGMFXPreset.self, from: zgmfxData)
        #expect(decodedZgmfx.snapshot.subtitleOCRLanguage == nil)
    }
}
