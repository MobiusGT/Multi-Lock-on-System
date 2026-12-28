# Karaoke alignment benchmark (21o)

This is a local developer experiment. The app, Kit and worker have no dependency on it. **MMS was trained on Karaoke Mugen timings, which may include some of these songs.** Treat this as an exploratory comparison against ten human timing tracks. Small differences are inconclusive.

## Run

Mount Media, Media2 and Downloads. Use the repository root and the four existing model directories named in `MODEL`. The tool checks for local model files and uses offline loading. Keep the private corpus and every output under the benchmark directory. Do not put song metadata in version control.

```sh
export B="$HOME/Library/Developer/MultiLockOnSystem/karaoke-bench"
export UV_PROJECT_ENVIRONMENT="$B/venv"
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$B"
(cd worker && uv lock --check)
bench_stage() {
  uv run --project worker --locked --extra dev --extra audio --extra romanize python tools/karaoke_bench.py --stage "$@"
}
bench_stage extract --song 1
bench_stage extract
bench_stage separate
bench_stage sync
bench_stage raw
bench_stage score
bench_stage vocals
bench_stage checks
bench_stage score
```

Before extraction, provide `songs.json` in the benchmark directory. This is an array in Song 1 through Song 10 order. Each object has an absolute local `video` and an array of `styles`. Optional keys include zero-based subtitle `track` (default 0), sibling subtitle basename `ass`, and `comments` (only karaoke-effect comments). Supply lowercase `english` words and zero-based `english_at` pairs of line and word indices for homographs. Use `kana` for exceptional syllable readings. Review the saved vocabulary before interpreting the language split. These are spelling decisions, independent of the timing scores.

Use `--song N` on any stage for a checkpoint. Run sync across the corpus before raw and score across the corpus before vocals or checks. The single-song score writes only that song's tables. Run stages in order again after changing inputs. Atomic JSON completion records key each prediction by setup code, worker code, dependency lock, local model metadata, prepared targets, cue times and audio provenance. The tool skips matching work and recalculates tables without loading models. A process lock serializes commands. Model loading is separate in `loads.jsonl`. Read `results.md` for tables and `results.json` for structured results. Each numeric directory has reference data, stems, per-pass predictions and a score file.

Run the model-free gate with the same environment.

```sh
uv run --project worker --locked --extra dev --extra audio --extra romanize python -B -m pytest -p no:cacheprovider tools/test_karaoke_bench.py
git diff --check
```

## Protocol

- Copy the embedded ASS stream losslessly or read the sidecar in place. Use the first audio stream with up to eight seconds of context on either side. A single input seek produces both PCM formats. Preserve the cue bounds separately from the cumulative karaoke clock. Skip template, code and fx events. Empty durations advance the clock. Spaces delimit words. Group duplicate visible lines by cue bounds and singer. Each style and actor combination has its own non-overlapping lanes.
- Separate 16 kHz mono and 44.1 kHz stereo inputs using the worker. Save the wet stems and run de-reverb on each in a second model phase. Sync uses only the wet stereo-derived vocal stem. Average compressed positive spectral flux at reference starts for lags of ±500 ms in 10 ms steps, standardize each line and maximize the equal-line mean. Positive lag means the vocal onset follows the tag. Report the bootstrap share of line resamples within 50 ms of that peak. Flag support below 80% or a search-edge maximum as unclear. Exclude only strong conflicting blocks of at least four lines on each side with peaks at least 200 ms apart. Stop below five usable songs. A flux peak estimates a common bias, not an independent acoustic hand label.
- A and B call the worker per line with the original syllable units. A uses MMS. B uses Qwen3 with preconverted targets to protect English. C uses Qwen3 per line on space-delimited words. D uses a single MMS encoder pass and one worker CTC path per lane. A line's token columns are masked outside its cue plus the worker's 350 ms margin. E gives Qwen3 all words in a lane. F runs the worker's MMS alignment inside each E word interval, including the normal audio padding. Its runtime includes E. No aligner receives reference syllable times. An unalignable interval contributes zero-length, zero-confidence targets at its start. Failures remain in the denominators.
- Subtract the same song offset from every start and end error except `signedRaw`. Report absolute median, absolute p90, inclusive 50 and 100 ms shares and signed median. For each statistic average the per-song values over songs with observations. Counts are pooled, and rate summaries weight songs equally. Word starts are scored at the first unit only. C and E have no syllable or held-end score. Syllable length bins are under 100, [100, 200), [200, 400] and over 400 ms. Held means at least 600 ms. Negative end errors are early.
- Choose the smallest mean song median, breaking ties by p90, among A/B/D/F for syllables and C/E for whole-word input. Compare B/C/E on word starts for the Qwen3 negative control. Selections are descriptive. The corpus also supplies the subsequent audio comparisons.
- A good line has median absolute start error at most 100 ms on its predicted units. Reject if mean confidence is below 25% or over 20% of units have zero duration. Report right and wrong rejections, bad accepts and each rule's contribution. The confidence-only diagnostic maximizes balanced accuracy in one-point steps on odd songs, taking the lowest tied limit. Test once on even songs. Matrices use bad/good rows and reject/accept columns. A split with only one class cannot establish a useful limit. No production threshold changes.
- Trace Qwen3 before repair, after repair and after cue clipping. A copied boundary changes to an adjacent repaired value. A new zero was unequal before repair. Compare B and C on identical word starts for input granularity and C and E for context.
- Pair adjacent songs by syllables per elapsed second, both directions. Cycle the donor's lines on the recipient's cues. For an instrumental control choose a three-second interval outside cues with audible backing in every half second and at most 5% vocal-to-mix power in each. Use the nearest-duration real line. Report missing intervals explicitly. This energy screen cannot prove absence of voice. Repeat A, D and the syllable winner with ±300 ms cue shifts against unchanged references.

## Findings


**MMS may have seen some references during training on Karaoke Mugen.** Ten songs contributed 137 lines, 1,631 syllables and 660 word starts. On raw audio, these are means of song medians and song p90s in milliseconds. Times exclude model loading. The line columns are counts.

| Setup | Syllable median / p90 | Within 50 / 100 ms | Word median / p90 | Within 50 / 100 ms | Right rejects | Wrong rejects | Bad accepts | Seconds |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A · MMS line | 49.5 / 292 | 57% / 81% | 57.5 / 289 | 50% / 78% | 6 | 4 | 10 | 2.09 |
| B · Qwen3 syllables | 247 / 1,572 | 26% / 38% | 153 / 1,421 | 31% / 43% | 96 | 32 | 1 | 2.34 |
| C · Qwen3 words | — | — | 346.5 / 1,788 | 22% / 32% | 105 | 18 | 6 | 2.16 |
| D · MMS song | 89 / 360 | 48% / 69% | 93.5 / 347 | 41% / 65% | 14 | 1 | 36 | 1.60 |
| E · Qwen3 song | — | — | 887.5 / 5,977 | 20% / 30% | 107 | 23 | 2 | 0.99 |
| F · E then MMS | 794.5 / 5,826 | 22% / 32% | 853.5 / 5,889 | 21% / 32% | 109 | 20 | 2 | 4.71 |

| Song | Vocal lag | A signed before correction | A median | B median | D median |
| --- | ---: | ---: | ---: | ---: | ---: |
| Song 1 | +40 | +20 | 40 | 135 | 40 |
| Song 2 | +40 | −10 | 60 | 220 | 40 |
| Song 3 | −100 | −140 | 50 | 520 | 60 |
| Song 4 | +30 | −5 | 60 | 285 | 170 |
| Song 5 | +30 | 0 | 40 | 250 | 50 |
| Song 6 | +40 | +10 | 40 | 225 | 40 |
| Song 7 | −10 | −50 | 45 | 290 | 120 |
| Song 8 | +50 | +40 | 30 | 170 | 20 |
| Song 9 | +50 | 0 | 80 | 240 | 310 |
| Song 10 | −90 (unclear) | −80 | 50 | 135 | 40 |

Song 10 had 79.5% bootstrap support. All ten were retained. The large errors of D on Songs 4, 7 and 9 matter to the mean. E exceeded two seconds of median word error on Songs 3 and 5. The song-wide variants did not consistently improve alignment.

### Why Qwen3 fails

- Only 4 units were under 80 ms and 12 under 100 ms. B rejected 124 of 133 lines with no unit under 80 ms. The step size alone cannot explain the failures.
- On the same word starts, changing B to C increased the median from 153 to 346.5 ms. Giving C an entire lane of context in E increased it to 887.5 ms. Neither intervention rescued this sample.
- In B the model predicted 351 equal start/end pairs before repair. Repair created 314 new zeros by copying adjacent times and resolved 14, leaving 651. Clipping or failed intervals contributed another 140. Median absolute start error before and after repair was about 340 and 334 ms before clipping. The model already made large errors.
- Of 128 rejections, 53 tripped only the zero-duration veto, 3 only confidence and 72 both. The rule rejected 32 of the 40 good B lines. Simply relaxing the confidence limit leaves most rejections intact.
- Odd-song confidence-only optima of 51% (A) and 24% (B) scored 58% and 57% balanced accuracy on even songs. The current combined rule scored 77% and 60%. These diagnostic limits do not justify changing production defaults.

### Language and note endings

A had the lowest word-start median on Japanese (57 ms versus B at 155.5 ms) and English (64 ms versus B at 176 ms). D was close on English at 66 ms. There were only 38 English words across five songs, so the English ranking is tentative. For A, the mean signed median end error was −103 ms on line endings, −123.5 ms on held syllables, and −134 ms on the 68 held line endings. The latter had 211 ms median absolute error. A fixed extension would overshoot some notes.

### Audio

| Input | A syllable median / p90 (ms) | C word median / p90 (ms) | Mean stem preparation (s) |
| --- | ---: | ---: | ---: |
| Mix | 49.5 / 292 | 346.5 / 1,788 | — |
| 16 kHz mono vocals | 62 / 322 | 165 / 1,560 | 185 |
| 16 kHz mono vocals, de-reverb | 62 / 322 | 161 / 1,517 | 225 |
| 44.1 kHz stereo vocals | 59 / 313 | 120.5 / 1,509 | 184 |
| 44.1 kHz stereo vocals, de-reverb | 63 / 310 | 109.5 / 1,384 | 224 |

The mix worked best for A. C improved with separation. Stereo had better average scores for C, but Song 10 alone accounts for 35.5 ms of the 44.5 ms advantage without de-reverb. The additional effect of de-reverb is too close to call. Even the best C variant put only 50% of word starts within 100 ms. This comparison covers C only among Qwen3 variants.

### Negative controls and shifted cues

The fixed donor pairs were Song 1 ↔ Song 5, Song 2 ↔ Song 9, Song 3 ↔ Song 10, Song 4 ↔ Song 6 and Song 7 ↔ Song 8. A accepted 1/137 mismatched lines and B accepted 0/137. Each accepted 0/10 instrumental controls. B also rejected 128/137 genuine lines, so its low false-accept count comes with a substantial cost.

With cues moved −300 / +300 ms, A scored 52 / 55 ms and D scored 88.5 / 87 ms. D changed less, but A stayed more accurate. A's p90 rose to 320 / 350 ms and its signed median held-ending error shifted to −256.5 / −63 ms. The input cue still matters for endings.

Keep A on the raw mix as the baseline. Next, evaluate end detection on held notes and diagnose Qwen3's uncorrected boundary predictions and repair separately. Validate any changes on a larger independent set with more English and known training provenance.
