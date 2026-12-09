## Pass 6 — SwiftData Migrations & Uncompiled Export/Parser Audit

Scope: the 8 listed files, read only. Nothing was compiled, so compile notes are from reading alone. Line numbers refer to the files as read.

**Summary:** There is no Critical finding. SwiftData lightweight migration looks safe. The real risks are runtime traps (crashes) in the ffprobe and `.ass` parsers, an unbounded read of external template files, a cache-hash gap, and SRT/ASS output corruption from untrusted text.

---

### P6-01 — High — `Dictionary(uniqueKeysWithValues:)` traps on case-colliding tags
- **Location:** `FFprobeParser.swift:439-441`, `:470-472`, `:501-503`
- **Problem:** Tag keys are lowercased and then passed to `uniqueKeysWithValues`. MKV and ffprobe output can contain keys that differ only by case (`title` and `TITLE`, `language` and `LANGUAGE`). That makes the runtime trap with "Duplicate values for key". One odd file crashes the whole probe.
- **Safe Fix Plan:** Use `Dictionary(…, uniquingKeysWith: { first, _ in first })` at all three sites. A small `lowercasedTags(_:)` helper would remove the duplication.

### P6-02 — High — Non-finite or huge chapter and duration values trap in `Int(...)`
- **Location:** `FFprobeParser.swift:497-500` (chapters), `:432-434` (duration), `:218` (`formattedDuration`), `:594-606` (fps)
- **Problem:**
  - `Double("inf")`, `Double("nan")` and `Double("1e300")` all parse successfully.
  - `Int((startSec*1000).rounded())` traps on NaN, Inf, or any value over `Int.max`, so a corrupt chapter table crashes the app.
  - `durationSeconds` can store NaN/Inf, and `Int(durationSeconds.rounded())` then traps later in the UI.
  - `parseFrameRate("inf/1")` returns `inf`.
  - Negative values are already clamped to 0, so that case is fine.
- **Safe Fix Plan:**
  - Add a `finiteSeconds(_:)` helper that returns nil unless `isFinite && 0 <= v <= 86_400*7`.
  - Use it for chapter start/end, duration, fps and ratio values, and fall back to the existing defaults.
  - Drop chapters with no valid start, and skip any chapter whose end is less than its start.
  - Make `formattedDuration` guard on `isFinite`.

### P6-03 — High — `.ass` timestamp parser: out-of-bounds index and Int overflow
- **Location:** `ChapterHelper.swift:375-394` (also `:313-314`), `MasterConsistencyAndASSMerge.swift:1019-1038` (also `:969-970`)
- **Problem:**
  - `parseASSTimestampMs("0:00:.")` makes `parts[2]` equal to `"."`. Splitting that on `.` gives `[]`, so `secParts[0]` crashes with an index out of range.
  - `Int(parts[0])` accepts huge or negative values, so `hours*3600*1000` overflows and traps.
  - Related overflow traps:
    - `rawStartMs + offsetMs`
    - `(Double(ev.startMs) * scale).rounded()` when `fpsScaleFactor` is `+inf` (`ASSMergeInput.init` at `:736` only checks `> 0`)
    - `Int.max` values for `globalTimingOffsetMs`
    - `ASSExporter.formatTimestamp` `(clamped + 5)` at `SubtitleExporter.swift:231`
    - the `cue.startMs + offset` additions at `SubtitleExporter.swift:196`, `:301-302` and `SubtitleQCLinter.swift:195-196`
- **Safe Fix Plan:**
  - Guard `!secParts.isEmpty`, and require `0 <= hours <= 99` and `0 <= minutes, seconds < 60`.
  - Use `multipliedReportingOverflow` / `addingReportingOverflow`, or clamp every operand to ±(100 h in ms).
  - Clamp the offset in `ASSStyleOptions.init` (about ±3,600,000 ms).
  - Clamp `fpsScaleFactor` to a finite range (for example 0.5…2.0).
  - Share one parser between `ChapterHelper` and `ASSStyleMerger` instead of keeping the two copies.

### P6-04 — High — External OP/ED template read has no bounds, regular-file check or safe decode
- **Location:** `ChapterHelper.swift:221-236`, existence checks at `:185-199`
- **Problem:**
  - `Data(contentsOf:)` has no size cap, so a huge file means unbounded memory.
  - Symlinks are followed.
  - A FIFO or device node blocks forever, and the call is synchronous.
  - `fileExists` returns true for directories.
  - The decode chain ends in `isoLatin1`, which never fails, so the final `String(decoding:)` branch is dead code.
  - A UTF-16 decode of arbitrary bytes can produce garbage.
- **Safe Fix Plan:**
  - Use `lstat` or `URLResourceValues` with `isRegularFileKey`, and reject symlinks (`isSymbolicLinkKey`) and non-regular files.
  - Cap the size (for example 2 MiB), then read through `FileHandle` with that limit.
  - Decode UTF-8 strictly, check the BOM for UTF-16, and otherwise fail with nil.
  - Cap the event count (for example 20k).
  - Make `matchedTemplates` use the same regular-file check.
  - Run loading off the main actor.

### P6-05 — Medium — `presetHash` ignores `skipOPEDChaptersInOCR` (stale cache)
- **Location:** `ShowPresetFingerprint.swift:148-178` (field added at `:68`, `:89`)
- **Problem:**
  - `ShowPresetSnapshot` carries `skipOPEDChaptersInOCR`, but `presetHash` never mixes it in.
  - Toggling the preset option does not change the hash, so Stage 1/2 caches stay valid even though OCR coverage changed.
- **Safe Fix Plan:**
  - Append `"skipOPED=1"` to the payload only when the flag is true.
  - Presets with the flag off keep their current hash, so no mass cache invalidation.
  - Also add a `stagesInvalidatedBySkipOPEDChange()` that returns the Stage 1 and later stages.

### P6-06 — Medium — SRT export: blank lines or forged cue blocks inside cue text
- **Location:** `SubtitleExporter.swift:201-208`, `:550-555` (`normalizeLineEndings`)
- **Problem:**
  - `normalizeLineEndings` only maps CR/CRLF to LF.
  - Cue text such as `"line\n\n99\n00:00:01,000 --> 00:00:02,000\nX"` (from OCR/STT, imported tracks, or a Master track) writes a blank line into the block.
  - SRT parsers read that as a new cue, which corrupts numbering and can inject forged cues.
  - `U+2028`, `U+2029` and `U+0085` pass through untouched.
- **Safe Fix Plan:**
  - Normalize `\u{2028}`, `\u{2029}`, `\u{0085}`, `\u{000B}` and `\u{000C}` to `\n`.
  - Split on `\n`, trim each line, drop empty lines, and re-join with `\n`.
  - Apply this to `body` and `secondary`, and reuse it in the ASS path.

### P6-07 — Medium — Template styles and events assume a standard column layout
- **Location:** `ChapterHelper.swift:301` and `:276-291`, `MasterConsistencyAndASSMerge.swift:925-933`, `:836`
- **Problem:**
  - Template `Style:` lines are copied verbatim into the master's `[V4+ Styles]`, which has a fixed 23-column `Format:`.
  - `[V4 Styles]` (SSA) templates or reordered columns produce misaligned styles that libass drops or misreads.
  - Events whose `Format` has fewer than 10 keys use `maxSplit = 9`, so a comma in the text field is cut off.
  - A template style named `Default`, `Top`, `Typeset` or `Secondary` is silently dropped, so its events use the master style.
- **Safe Fix Plan:**
  - Rebuild each style line in master order from a `styleFormat`-keyed map, filling missing columns with defaults.
  - Use `maxSplit = keys.count - 1`.
  - Rename colliding template styles (for example `OP_<name>`) and rewrite the style field in that template's events.

### P6-08 — Medium — Suggested-fix text corrupts lines (`replaceWholeWord`)
- **Location:** `MasterConsistencyAndASSMerge.swift:248`, `:271`, `:628-640`
- **Problem:**
  - For `.keep` and `.flagMismatches`, the fix replaces *every* `\bTanaka\b` in the line with `Tanaka-san`.
  - A line like `"Tanaka-san asked Tanaka"` becomes `"Tanaka-san-san asked Tanaka-san"`.
  - The suggestion is offered as a one-click fix, so it silently writes bad text.
- **Safe Fix Plan:**
  - Replace only the bare form, using the same negative-lookahead pattern as the `barePattern` at `:199` (`\bStem\b(?![\-\s](?:san|…)\b)`).
  - Or replace only the matched `NSRange`, and keep that range in `StemOccurrence`.
  - Use the same approach for the `.flagMismatches` bare branch.

### P6-09 — Medium — Regexes compiled per line in glossary drift (O(entries × lines) compilations)
- **Location:** `MasterConsistencyAndASSMerge.swift:511-512`, `:540-541`, plus `:614-640` helpers
- **Problem:**
  - `exactPattern` and each alias pattern are built and compiled inside `for line in lines`.
  - A 500-cue episode with 200 glossary entries is more than 100k `NSRegularExpression` compilations on the caller thread.
  - Expect seconds of stall if this runs on the main actor.
  - `replaceWholeMatch` and `replaceWholeWord` also compile per issue, which is minor.
- **Safe Fix Plan:**
  - Compile `exactRe` and `aliasRes` once per entry, before the line loop.
  - Optionally cache lowercased lines.
  - Cap the glossary at about 500 entries.
  - Document that the linter must run via `Task.detached` or off the main actor.

### P6-10 — Medium — Skip intervals are end-inclusive
- **Location:** `ChapterHelper.swift:135-163`, `:99-105`
- **Problem:**
  - `ClosedRange` and `range.contains` mean a cue that starts exactly at `chapter.endMs` is skipped.
  - That timestamp is the first frame of the next chapter, and ffprobe chapters are normally half-open `[start, end)`.
  - Merging with `<= last.upperBound` also fuses adjacent OP and ED chapters.
  - The title patterns match a bare `intro`, `ed` or `op` word (for example "Ed's Revenge", "Intro to the Gang") in any 45–150 s chapter. This hides real dialogue from OCR.
- **Safe Fix Plan:**
  - Use half-open intervals (`Range<Int>`, `lower <= t && t < upper`).
  - Merge only on strict overlap (`range.lowerBound < last.upperBound`).
  - Require the whole title to match, or drop the bare `intro`, `ed` and `op` alternatives unless they are the full title.

### P6-11 — Low — Stage2 selection: duplicate IDs and a non-strict-weak-order comparator
- **Location:** `Stage2EscalationHelper.swift:132-182`
- **Problem:**
  - Duplicate candidate IDs are not de-duplicated, so the same cue can be returned twice and use up the per-episode cap or spend.
  - The comparator uses `abs(diff) > 0.001`, which breaks transitivity, so ordering can vary between runs.
  - A NaN `confidenceScore` makes `Stage2ConfidenceTier(score:)` return `.high`, so the cue is never escalated.
  - Empty inputs are handled correctly.
- **Safe Fix Plan:**
  - Keep the first or worst candidate per id (`Set<String>` seen) before sorting.
  - Compare scores quantized to 0.001 (`Int((s*1000).rounded())`).
  - Treat non-finite scores as `0`.

### P6-12 — Low — ASS override-tag injection from cue text
- **Location:** `SubtitleExporter.swift:407-410`, `MasterConsistencyAndASSMerge.swift:973`
- **Problem:**
  - `escapeASSText` does not neutralize `{` and `}`.
  - OCR or imported text such as `{\pos(0,0)\fs200}` becomes real override tags.
  - Newline-based forgery of headers is not possible, because every line is prefixed with `Dialogue:`. Template `rawText` is also single-line.
  - Other control characters (such as NUL) are not stripped from the style name, actor name or `Title:`.
- **Safe Fix Plan:**
  - Escape user-supplied braces as `\{` and `\}`, or replace them with `(` and `)`. Apply the same to the `{`/`}` inside the `{\i1}` prefix logic.
  - Strip C0 controls and `U+2028`/`U+2029` in `sanitizeHeaderField` and `sanitizeEventName`.
  - Leave template and merge `rawText` untouched (it is intentionally raw ASS).

### P6-13 — Low — Non-literal SwiftData default for `honorificsPolicyRaw`
- **Location:** `DataModels.swift:532` (same pattern at `:39` and `:76`)
- **Problem:**
  - `HonorificsPolicy.flagMismatches.rawValue` is a cross-module enum expression, not a literal.
  - Every new `@Model` field is a primitive, `Bool`, `String` or `String?` with a default, and the enum is stored as a raw `String`, so there is no `NULL` or Codable-struct risk.
  - `skipOPEDChaptersInOCR`, `openingTemplateASSPath`, `endingTemplateASSPath`, `probedChaptersJSON`, `wasEscalated` and `escalatedByModel` are all safe.
  - The only exposure is that the migration default depends on macro handling of a non-literal expression.
- **Safe Fix Plan:**
  - Use the literal `"flag_mismatches"` as the inline default.
  - Keep the computed `honorificsPolicy` fallback (`?? .flagMismatches`), which already tolerates unknown values.
  - Do the same for `statusRaw = "queued"` and `inputSourceKindRaw` as a cheap safeguard.
  - Test by opening a v1.0 store copy.

### P6-14 — Low — Duplicate `MasterConsistencyIssue.id` values
- **Location:** `MasterConsistencyAndASSMerge.swift:402`, `:421`, `:442`, `:460`, `:232`
- **Problem:**
  - Kinship ids use only `pairKey + lineID`.
  - Two different hits on one line (`Onii-chan` and `Onii-san`) have the same id but different snippets, so the dedup key doesn't remove them.
  - SwiftUI `ForEach` then sees duplicate ids and misrenders.
  - `hon-drop` ids can also repeat when the same match occurs twice.
- **Safe Fix Plan:** Append `m.range.location` or a running counter to every id, or assign `id` after dedup using the enumerated index.

### P6-15 — Low — Polynomial regex backtracking on long brace runs
- **Location:** `SubtitleQCLinter.swift:439-442`, `:408`, `MasterConsistencyAndASSMerge.swift:756`
- **Problem:**
  - Patterns such as `\{\\[^}]*i1[^}]*\}` and `\{\\[^}]*p[1-9]` are O(n²) on a long `{\…` run with no `}`.
  - They are not exponential, and normal cue text is short.
  - An imported `.ass` event with a megabyte of `{\\\\…` would stall the lint.
- **Safe Fix Plan:** Skip regex checks when `text.utf16.count > 2000`. Or replace the checks with one linear scan that tracks brace spans.

---

### Bonus Static Compile Issues
- **Ambiguous overloads (will not compile at call sites):** `SubtitleQCLinter.lint(cues:assStyle:)` (`:169`) and `lint(cues:globalTimingOffsetMs:)` (`:176`) both have defaulted second parameters. A call like `SubtitleQCLinter.lint(cues: x)` is ambiguous. Remove the default on one of them.
- **Types not visible in the 8 files** (confirm they are public, `Sendable`, and conform as used):
  - `ZoneKind` must be `Hashable` and `RawRepresentable`. It is a dictionary key at `SubtitleQCLinter.swift:192` and uses `.rawValue` at `:375`.
  - `NormalizedRect` must be `Equatable` and `Codable`, and `clamped()` must reject NaN.
  - `PipelineStage` must be `CaseIterable` and `Sendable`.
  - Others to confirm: `ExclusionMask`, `StyleSampleReference`, `Stage2VisionEngine`, `GeminiModelCatalog.defaultQAModelID`, `TranslationRevisionEntry`, `ReleaseNotesBuilder`, `OriginalCCReferenceHelper`, `AlignedSTTContext`, `InputSourceKind`, `CropEdge`.
- **`%d` with `Int`:** the format strings at `SubtitleExporter.swift:186` and `:236`, `ChapterHelper.swift:74`, `FFprobeParser.swift:223` and `SubtitleQCLinter.swift:488` use `%d` with 64-bit `Int` arguments. This works for small values, but `%ld` is correct on arm64.
- **Swift 6 concurrency:** no errors seen in these files. `public enum X: Sendable` namespaces and value types are fine, and `DataModels.swift` keeps `@Model` classes non-`Sendable`.

---

### Checked, no issue found
- `@Model` additions: `skipOPEDChaptersInOCR`, `openingTemplateASSPath?`, `endingTemplateASSPath?`, `probedChaptersJSON` (`"[]"`), `wasEscalated`, `escalatedByModel?`. Enum persistence is raw `String`, so there are no `NULL` rows or crashes on lightweight-migration fetch (see P6-13 for the default literal).
- Decode paths for `probedChapters` and `translationRevisions` use `try?` with a `[]` fallback. `MediaChapter` and `ShowPresetSnapshot` decode with `decodeIfPresent` defaults, so old stored JSON stays readable.
- ASS header forgery: every emitted event line is prefixed with `Dialogue:`, and the merge parses structure line by line. A text `\n` is converted to `\N`, and a CR is stripped. Header text (`Title`, font name) strips CR/LF, and a comma in a font name or actor is replaced.
- Template event text cannot hold a raw newline, because the input is split on `\n`. `Style:` and event field commas are bounded by `maxSplit`.
- ASS merge ordering is stable (`startMs`, `layer`, `order`). Non-`Dialogue` trailing lines stay at the end, and the `stylesToAppend` insert point is correct, including the case where it equals `eventsStart`.
- The chapter title regexes (`previewPattern`, `openingPattern`, `endingPattern`, `nonThemeExclusionPattern`) are linear, with no nested quantifiers (no ReDoS).
- `ChapterHelper` rejects zero or negative durations and enforces the 45–150 s and 5–45 s bounds. `MediaChapter` clamps `end >= start`.
- `SubtitleQCLinter` overlap sweep: sorted, tracks the max end, and is O(n log n). Touching cues are not flagged. The honorific linter and the Levenshtein code in `Stage2EscalationHelper` are bounded and have no division by zero.
- `Stage2EscalationHelper` returns `[]` for disabled config, empty candidates, empty provider or model, and when the escalation target equals the primary. `maxCuesPerEpisode <= 0` is guarded before `prefix`.
- `ShowPresetFingerprint`: the glossary hash is order-independent and trims input. The zones hash uses a fixed POSIX locale and sorted masks. The stage-invalidation lists are consistent.
- `SubtitleExporter`: it validates the directory and writability, writes atomically, and strips `/` and `:` from the stem. `filterAndSort` is deterministic with a tie-break on index.
- ffprobe argument array: `-protocol_whitelist file` is set, and the path is passed as an argv element with no shell.
