# Karaoke Animation Mechanics (Distilled Reference)

> **Scope:** Pure-Swift ASS karaoke animation emission and live PsychoFrame `.inMemoryLibassHotReload` preview for Multi Lock-on System (MLS `19d-2`).
> **Permitted Tags:** `\k`, `\kf`, `\ko`, `\fad`, `\t`, `\blur`, `\bord`, `\fsp`, `\fscx`, `\fscy`, `\frz`, `\1c`, `\2c`, `\3c`, `\alpha`, `\pos`, `\an5`, plus `\move` and `\clip` **strictly for Karaoke**.
> **Forbidden:** `\p` vector drawing, Lua scripting, and video re-encoding.
> **Golden Fixture Invariant:** When `assStyleProfile == nil`, `staffCredits` is blank/nil, no speaker overrides, no `.assTopStyle` TL notes, and no karaoke styles/animations are set, `ASSExporter` output must remain byte-identical to golden fixtures.

---

## 1. Single-Event Fast Path vs. 3-Phase Split Path

Keep `.ass` output compact by choosing the emitter path deterministically from the active animation stack:

| Path | Condition | Output |
| :--- | :--- | :--- |
| **Single-Event Fast Path** | Only line-level and fill effects are enabled: `\k` / `\kf` / `\ko`, Soft Fade (`\fad`), Line Blur/Focus Pull (`\blur` + `\t`), Tracking Expand (`\fsp` + `\t`), Scale Pop-In (`\fscx`/`\fscy` + `\t`), Line Slide-In/Out (`\move`), Curtain/Wipe Reveal (`\clip` + `\t`). | **1 Dialogue event** per cue at `baseLayer`. |
| **3-Phase Split Path** | Any active-syllable spatial or per-syllable beat effect is enabled: **Bounce/Hop** (`\move`), **Scale Pop/Pulse**, **Glow Surge**, **Color Flash**, **Letter-Spacing Breathe**, **Gentle Tilt**, or **Dim Unsung / Fade Sung**. | Up to **3 non-overlapping events per syllable** (`Lead-in`, `Active Beat`, `Post-sung`) using `\an5` center-anchored coordinates. |

---

## 2. Centisecond Quantization Guard

ASS `\k` / `\kf` / `\ko` durations quantize to `10 ms` centiseconds, while event `Start`/`End` timestamps also serialize at `10 ms` precision (`H:MM:SS.cc`) and `\t(t1, t2, ...)` operates in milliseconds relative to the event's `Start`.

* Convert cue start/end and every syllable duration to integer centiseconds (`cs`) up front.
* Compute cumulative syllable boundaries strictly from the quantized `cs` array:
  * `sylStartCs[i] = lineStartCs + sum(durCs[0..<i])`
  * `sylEndCs[i] = sylStartCs[i] + durCs[i]`
  * Clamp final `sylEndCs` to `lineEndCs`.
* Derive all split-event `Start`/`End` timestamps and `\t(t1, t2, ...)` offsets (`durMs = durCs * 10`, `halfMs = max(10, durMs / 2)`) from this single quantized timeline so Phase 1 $\rightarrow$ Phase 2 $\rightarrow$ Phase 3 transitions never flash a 1-frame gap or double-draw overlap.

---

## 3. Exact Whitespace & Syllable Geometry (`RenderedWidthMeasureEngine`)

When splitting a line into per-syllable `\pos(cx, cy)` / `\move(...)` events, never strip whitespace before measuring.

1. Measure each syllable's `prespaceWidth`, `glyphWidth`, and `postspaceWidth` at the script's `PlayResX` / `PlayResY` and active font/size/spacing (`\fsp`) via `RenderedWidthMeasureEngine`.
2. Compute total line advance: `lineWidth = sum(prespaceWidth + glyphWidth + postspaceWidth)`.
3. Compute horizontal origin `lineLeftX` from the line's alignment (`\an1/\an4/\an7`: `marginL`; `\an2/\an5/\an8`: `(PlayResX - lineWidth) / 2`; `\an3/\an6/\an9`: `PlayResX - marginR - lineWidth`).
4. For each syllable `i` at running cursor `cursorX`:
   * `glyphLeftX = cursorX + prespaceWidth`
   * `cx = glyphLeftX + glyphWidth / 2`
   * `cy` = vertical center of the line's baseline box at `PlayResY` (accounting for `marginV` and alignment).
   * Advance `cursorX += prespaceWidth + glyphWidth + postspaceWidth`.
5. Emit trimmed glyph text at `\an5\pos(cx, cy)` (or `\move(...)`), skipping pure-whitespace syllables so no empty events are emitted while preserving exact visual spacing.

---

## 4. 3-Phase Syllable Lifecycle (Split Path)

For each non-whitespace syllable `i` with quantized `[sylStart, sylEnd]` and duration `durMs = (sylEnd - sylStart) * 10`:

### Phase 1 — Lead-in / Unsung (`lineStart` $\rightarrow$ `sylStart`, `Layer = baseLayer`)
* **Omit** if `sylStart <= lineStart`.
* Position at `\an5\pos(cx, cy)` (or apply Line Slide-In `\move` offset).
* Render in unsung color (`\1c = style.secondaryColor`; if **Dim Unsung** is active, apply unsung `\alpha`).
* Apply any enabled Line Entrance effects (`\fad(inMs, 0)`, entrance `\blur`/`\fsp`/`\fscx\fscy` `\t`, or entrance `\clip`).

### Phase 2 — Active Beat (`sylStart` $\rightarrow$ `sylEnd`, `Layer = baseLayer + 1`)
* **Higher ASS `Layer` (`baseLayer + 1`)** guarantees hopping, scaling, or glowing syllables draw cleanly *over* adjacent syllables.
* **Omit** if `sylEnd <= sylStart`.
* Stack all enabled beat effects cleanly inside a single `{...}` override block (using `half = max(10, durMs / 2)` scaled by user `speed` / `intensity`):
  * **Syllable Bounce / Hop (`\move`):** Upward arc by `hopPx` (`\move(cx, cy, cx, cy - hopPx, 0, half)`); for a full up-and-down bounce without two `\move` tags on one event, emit two contiguous half-beat sub-events (`[sylStart, sylMid]` moving `cy -> cy - hopPx`, `[sylMid, sylEnd]` moving `cy - hopPx -> cy`), or settle cleanly at Phase 3.
  * **Scale Pop / Pulse:** `\t(0, half, \fscx{S}\fscy{S})\t(half, durMs, \fscx100\fscy100)`
  * **Glow Surge:** `\t(0, half, \blur{peakBlur}\bord{peakBord})\t(half, durMs, \blur{baseBlur}\bord{baseBord})`
  * **Color Flash:** `\t(0, half, \1c{flashPrimary}\3c{flashOutline})\t(half, durMs, \1c{primary}\3c{outline})`
  * **Letter-Spacing Breathe:** `\t(0, half, \fsp{peakFsp})\t(half, durMs, \fsp{baseFsp})`
  * **Gentle Tilt:** `\t(0, half, \frz{peakDeg})\t(half, durMs, \frz0)`
  * **Dim Unsung / Fade Sung:** Transition `\alpha` from unsung alpha to `&H00&` at `0..half`.
  * Retain `\k`/`\kf`/`\ko` fill tag on the syllable when sweep fill is desired alongside beat transforms.

### Phase 3 — Post-sung / Lead-out (`sylEnd` $\rightarrow$ `lineEnd`, `Layer = baseLayer`)
* **Omit** if `sylEnd >= lineEnd`.
* Position at `\an5\pos(cx, cy)` in sung color (`\1c = style.primaryColor`; if **Fade Sung** is active, animate `\alpha` toward dimmed alpha).
* Apply any enabled Line Exit effects (`\fad(0, outMs)`, exit `\move`, exit `\clip`, or exit `\blur`/`\fsp` `\t`).

---

## 5. `\clip` Overshoot Padding (Curtain / Wipe Reveal)

Libass clips strictly to the rectangle `(x1, y1, x2, y2)` in `PlayResX`/`PlayResY` coordinates, which slices off outer borders, glows, and drop shadows on edge glyphs if the box is tight.

* Compute padding: `pad = ceil(outline + shadow + maxBlur + 2)` px.
* Full padded line box:
  * `x1 = floor(lineLeftX - pad)`
  * `y1 = floor(lineTopY - pad)`
  * `x2 = ceil(lineLeftX + lineWidth + pad)`
  * `y2 = ceil(lineBottomY + pad)`
* **Curtain / Wipe Reveal (Left $\rightarrow$ Right):** Start at `\clip(x1, y1, x1, y2)` and animate `\t(0, entranceMs, \clip(x1, y1, x2, y2))`.
* **Exit Wipe:** Animate `\t(exitStartMs, lineDurMs, \clip(x2, y1, x2, y2))`.

---

## 6. Live Preview via PsychoFrame `.inMemoryLibassHotReload`

* Sub Review and Karaoke preview feed the generated `.ass` script (header + `[V4+ Styles]` + active cue's emitted Dialogue event(s)) directly into PsychoFrame's already-enabled `.inMemoryLibassHotReload` renderer.
* Keep the rendered libass overlay inside the same transform space as `VideoZoom` so `1.0x–8.0x` zoom and pan lock 1:1 with the video.
* Honor the **Subtitle on Video** Display-menu toggle (pass an empty/disabled live script when toggled off).
* Preserve `embeddedSubtitlePolicy = .off`, `decoderPolicy = .automatic`, `hdrOutputEnabled`, leaf-isolated `controller.clock` / `hdrOutputMode`, and `AppModel.playbackControllers` teardown registration.