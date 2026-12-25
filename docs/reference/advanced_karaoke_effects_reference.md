# Advanced Karaoke Effects Reference (Milestone 19h)

Distilled specification extending MLS's `19g` 4-slot Karaoke Effects Engine into a **5-slot no-code engine** covering Multi-Color Gradients, Two-Layer Pop-Off & Fall, Fade to Glowing Outline, Pop & Return variants, Behind-Syllable Shape Pops (`Layer 0`), and every major classic and modern fansub karaoke technique—powering **100+ one-click curated presets** with zero manual Lua required.

---

## 1. Multi-Color Gradients (`KaraokeGradientConfig`)

* **Color Stops:** `2...5` customizable stops (plus 12 built-in quick palettes: *Sunset*, *Neon Cyber*, *Pastel Mint*, *Rainbow*, *Ice*, *Fire*, *Sakura*, *Gold*, *Twilight*, *Emerald*, *Crimson*, *Hologram*).
* **Targets (`GradientTarget`):**
  * `fill` (`\1c` only)
  * `outline` (`\3c` only)
  * `both` (independent or synced `\1c` + `\3c`)
* **Modes (`GradientMode`):**
  1. **`vertical`**: 8 stacked horizontal `\clip(x0, yBand, x1, yBandNext)` strips (optional 12-band *Ultra* toggle) interpolating top -> bottom across the line's bounding height.
  2. **`horizontalLine`**: left-to-right color interpolation across the full line width (`x_glyph / lineWidth`).
  3. **`horizontalPerSyllable`**: each syllable independently spans the full `0.0 -> 1.0` stop range across its own width.
  4. **`perCharacterStep`**: emits per-character inline color tags (`{\1c&H...&}` / `{\3c&H...&}`) stepping smoothly across the gradient stops with zero `\clip` overhead (ideal for `\3c` rainbow outlines).

---

## 2. Expanded Line Entrances & Exits (14 New Advanced Variants -> 26 Total)

Added on top of `19g`'s 12 line effects:

1. **`shearSkewSlide`**: Text leans forward (`\fax-0.35`) while sliding in via `\move`, then snaps upright (`\fax0`) like a fast anime title card.
2. **`mirrorReflection`**: Emits a flipped (`\frx180`) faded reflection beneath the baseline (`y + height`, `\alpha&HB0&\blur2`) that tracks the line's entrance and exit.
3. **`scatterAssemble`**: Characters start at deterministic seeded `(x ± dx, y ± dy)` offsets with `\frz` rotation and converge cleanly onto the baseline (dispersing on exit).
4. **`zoomOutSlam`**: Starts oversized (`\fscx220\fscy220\blur6\alpha&HFF&`) and slams down to `100%` with crisp focus.
5. **`elasticAccordion`**: Line compresses horizontally (`\fscx20`) then springs open (`\fscx110 -> \fscx100`).
6. **`blurDissolveExit`**: Classic dreamy anime ED fade-out (`\blur0 -> \blur12` paired with `\alpha&HFF&`).
7. **`curtainSplitCenter`**: `\clip` opens symmetrically from the horizontal center of the line outward to both edges (and closes inward on exit).
8. **`blindsVenetian`**: 4–6 horizontal `\clip` slats opening in sync like venetian blinds.
9. **`carouselArc3D`**: Characters arc in along a 3D perspective curve (`\fry±65` + vertical offset) onto the baseline.
10. **`tornadoVortex`**: Characters spiral inward/outward using `\org(lineCenterX, lineCenterY)` + `\t(\frz±180\fscx0\fscy0)`.
11. **`freezeShatter`**: On exit, splits characters into slight diagonal `\move` + `\frz` shards with crisp icy `\1c&HFFFFFF&` flash before fading.
12. **`vhsTrackingWarp`**: Brief horizontal `\clip` band shifts + `\fax` skew jitter mimicking analog VHS tracking lock-in.
13. **`filmBurnFlicker`**: Warm amber/white `\1c` + `\blur4` exposure flicker fading into clean text (vintage cinema OP/ED look).
14. **`mosaicTileReveal`**: Staggered per-character `\fscx0\fscy0 -> 100` pop-in in deterministic pseudo-random order.

---

## 3. Expanded Syllable Fills & Optical Sweeps (10 New Advanced Variants -> 16 Total)

Added on top of `19g`'s 6 syllable fills:

1. **`centerOutWipe`**: `\clip` expands symmetrically outward from syllable center `sx` to `[sylLeft, sylRight]` over `kdur`.
2. **`liquidFill`**: `\clip` rises bottom-to-top (or pours top-to-bottom) across the syllable height over `kdur`.
3. **`glossLightSweep`**: Narrow bright white `\clip` sliver (`10–14 px` wide) sweeps left-to-right across the syllable on `Layer + 1` with `\blur2\1c&HFFFFFF&` (metallic/glossy OP sheen).
4. **`chromaticSplitSweep`**: Offset cyan (`&HFFFF00&`) and magenta (`&HFF00FF&`) ghost layers (`±3 px` horizontal `\move`) snap back together as the syllable finishes.
5. **`dualBorderNeonTube`**: Layered `\bord6\blur5\3a&H80&` outer neon halo + crisp `\bord1.5\3c&HFFFFFF&` inner core that ignites on syllable hit.
6. **`spotlightCutout`**: Uses inverse clip (`\iclip`) / bright `\clip` circular or pill band sweeping across the syllable so only the active slice illuminates.
7. **`laserScanline`**: Thin `2–3 px` bright horizontal `\clip` scanline (`\1c&HFFFFFF&\blur2`) sweeps top-to-bottom across the syllable as it activates.
8. **`bouncingBallGuide`**: Classic sing-along bouncing dot/orb (`\p1` circle on `Layer + 2`) hopping in parabolic 2-segment `\move` arcs above each syllable center right on beat.
9. **`calligraphyBrushReveal`**: Diagonal `\clip` + slight `\blur1.5` stroke reveal mimicking ink brushing onto paper.
10. **`halftonePopFill`**: Bold comic-style thick black outline (`\bord4\3c&H000000&`) with bright offset drop shadow (`\shad4`) snapping in on `\k`.

---

## 4. Pop-Off & Fall (`PopOffFallConfig`)

Two distinct structural modes, each supporting **6 physics/motion variants** and **3 detach granularities**:

* **Structural Modes:**
  1. **`detachOnly`**: The syllable/characters themselves pop off the baseline and fall away (nothing remains at the baseline after detach).
  2. **`twoLayerLeaveBehind`**: Emits **two full karaoke layers**:
     * **`Layer 0` (Static Background Karaoke):** The full karaoke line stays anchored in place (retaining its normal fill/sweep/gradient/outline state).
     * **`Layer + 1` (Detaching Foreground Layer):** A duplicate copy pops off the static background layer according to the chosen granularity and physics variant, then fades out (`\alpha&HFF&`).
* **Detach Granularity (`DetachGranularity`):**
  * `singleCharacter`: 1 character detaches at a time (staggered by `35–60 ms` across the syllable).
  * `multiCharacterChunk`: 2–3 characters detach together as staggered chunks.
  * `wholeSyllable`: the entire syllable detaches as one unit at syllable start (or peak).
* **6 Physics / Motion Variants (`PopOffPhysics`):**
  1. **`gravityArcDrop`**: 2-segment `\move` (short upward pop `y - 18` -> downward fall `y + 70`) + `\frz` tumble (`±25°–65°`) + fade out.
  2. **`straightPlunge`**: crisp drop straight down (`y -> y + 85`) with slight acceleration and fade.
  3. **`windScatter`**: angled horizontal + vertical drift (`x ± 55, y + 40`) with gentle spin.
  4. **`shrinkOutTumble`**: pop up + spin (`\frz±90`) while shrinking (`\fscx100\fscy100 -> \fscx30\fscy30`) and fading.
  5. **`flip3DFall`**: `\frx`/`\fry` 3D tumble (`0 -> 180°`) combined with downward `\move`.
  6. **`floatUpEvaporate`**: detaches upward (`y -> y - 55`) with `\blur3` + soft fade.

---

## 5. Fade to Glowing Outline (`GlowOutlineVariant`)

Uses the classic fansub hollow-fill technique (`\1a&HFF&` while keeping `\3c`, `\bord`, and `\blur` active):

1. **`softDissolveHollow`**: smooth `\t(\1a&HFF&\blur2)` over `kdur`.
2. **`flashFlareToHollow`**: thick bright border flare (`\3c&HFFFFFF&\bord7\blur3`) at syllable hit -> transitions via `\t` to thin glowing accent outline (`\1a&HFF&\bord2\blur2`).
3. **`popPlusHollow`**: `130%` scale pop + white border flash -> settles at `100%` hollow glowing outline.
4. **`neonPulseHollow`**: hollow outline (`\1a&HFF&`) with pulsing `\blur2 -> \blur5 -> \blur2` glow cycles.
5. **`lingerPostSyllable`**: stays solid during active `kdur`, then dissolves to a lingering hollow outline (`postsyl` tail `+400 ms` after syllable end).

---

## 6. Pop & Return + Kinetic Beat Variants

### Pop & Return (`PopReturnVariant`, 7 variants)
1. **`crispScalePop`**: clean `100% -> 128% -> 100%` bounce.
2. **`popWhiteBorderFlash`**: `130%` scale pop paired with a brief white `\3c&HFFFFFF&\bord4\blur2` flash returning to normal style.
3. **`elasticOvershoot`**: `100% -> 132% -> 94% -> 104% -> 100%` spring settle.
4. **`popGlowHalo`**: emits a lower `\blur5\3a&H70&` bloom layer that expands `140%` and fades while the main text pops `120% -> 100%`.
5. **`tiltPop`**: `122%` pop with a quick `\frz±8°` kick returning to `0°`.
6. **`perCharacterWavePop`**: staggered per-character pop rippling left-to-right across the syllable.
7. **`squashPop`**: brief anticipation squash (`\fscx112\fscy88`) -> vertical pop (`\fscx95\fscy124`) -> `100%`.

### Additional Advanced Kinetic Beats (11 New Variants)
1. **`waveRipple`**: Per-character vertical sine-wave ripple (`y ± 8 px`) traveling across the active syllable.
2. **`pendulumSwing`**: Sets `\org(sx, sy - 40)` above the syllable and swings `\frz+12 -> -8 -> 0` like a hanging sign.
3. **`heartbeatDoublePulse`**: Two rapid scale pulses (`100 -> 122 -> 104 -> 116 -> 100`) synced to the first half of `kdur`.
4. **`glitchSlice`**: Splits the active syllable into 2–3 horizontal `\clip` bands shifted `±4–8 px` horizontally for `80–120 ms` before snapping clean.
5. **`inkBleedBloom`**: Expanding `\blur0 -> \blur8` + `\fscx115\fscy115` ghost layer underneath that blooms outward like watercolor/ink.
6. **`strobeFlash`**: Rapid alternating `\alpha` or `\1c` flash (2–3 beats) for high-energy EDM/cyber OPs.
7. **`typeJumpHold`**: Crisp upward `\move` (`y -> y - 10`) that holds elevated during `kdur`, then drops cleanly back to `y` on syllable end.
8. **`motionEchoRibbon`**: Emits 3 staggered ghost copies (`40 ms` apart, alphas `&H60&`, `&H90&`, `&HC0&`) trailing behind the active beat.
9. **`rubberBandStretch`**: Horizontal elastic stretch (`\fscx128\fscy82 -> \fscx88\fscy114 -> \fscx100\fscy100`).
10. **`wobbleJello`**: Alternating `\fax+0.18 -> -0.14 -> +0.06 -> 0` shear wobble on beat.
11. **`verticalSplitSnap`**: Splits syllable into top and bottom `\clip` halves that briefly separate `±4 px` vertically and snap shut.

---

## 7. Expanded Vector Particles (`19g` Slot 4 + 6 New Shapes & 4 New Paths)

### 6 New Original CC0 `\p1` Shapes (18 Total)
| Shape | ASS `\p1` Drawing String |
| :--- | :--- |
| **Snowflake** | `m 0 -10 l 1 -2 l 8 -6 l 2 0 l 8 6 l 1 2 l 0 10 l -1 2 l -8 6 l -2 0 l -8 -6 l -1 -2` |
| **Raindrop** | `m 0 -10 b 3 -4 6 1 6 4 b 6 8 3 10 0 10 b -3 10 -6 8 -6 4 b -6 1 -3 -4 0 -10` |
| **Flame Wisp** | `m 0 -11 b 5 -5 8 1 5 7 b 3 10 -3 10 -5 7 b -8 1 -5 -5 0 -11` |
| **Butterfly** | `m 0 -2 b -5 -10 -11 -6 -8 1 b -10 7 -4 10 0 4 b 4 10 10 7 8 1 b 11 -6 5 -10 0 -2` |
| **Crescent Moon** | `m 2 -10 b -6 -9 -10 -2 -8 5 b -5 10 2 11 7 7 b 1 8 -3 4 -3 -1 b -3 -6 0 -9 2 -10` |
| **Pixel Square** | `m -5 -5 l 5 -5 l 5 5 l -5 5` |

### 4 New Deterministic Motion Paths (11 Total)
8. **`fireworksBurst`**: Rises briefly then bursts radially into 6–8 fast sparks that curve slightly downward with gravity.
9. **`snowfallDrift`**: Gentle diagonal downward drift (`x + 12, y + 48`) with slow `\frz` spin and soft fade.
10. **`cometStreak`**: Fast diagonal streak across the syllable with stretched `\fscx180\fscy50\blur2` tail.
11. **`matrixRain`**: Vertical falling pixel/diamond columns (`x` fixed, `y - 24 -> y + 36`) with crisp alpha fade.

---

## 8. Slot 5: Behind-Syllable Shape Pops & Line Backdrops (`BehindSyllableBackdrop`)

Dedicated **`Layer 0`** composable slot anchored to each syllable's center `($scenter, $smiddle)`, stackable with Slots 1–4:

* **Shapes:** All 18 CC0 `\p1` shapes + 5 dedicated backdrop shapes:
  * **Hollow Ring / Circle:** `m 0 -10 b 6 -10 10 -6 10 0 b 10 6 6 10 0 10 b -6 10 -10 6 -10 0 b -10 -6 -6 -10 0 -10` *(with `\1a&HFF&\bord2`)*
  * **Hexagon:** `m 0 -10 l 9 -5 l 9 5 l 0 10 l -9 5 l -9 -5`
  * **Underline Bar:** `m -10 -1 l 10 -1 l 10 1 l -10 1` *(scaled to syllable width)*
  * **Brushstroke Slash:** `m -14 2 b -6 -4 6 -5 14 -2 b 8 4 -4 5 -14 2`
  * **Lens Flare Cross:** `m 0 -14 l 1 -1 l 14 0 l 1 1 l 0 14 l -1 1 l -14 0 l -1 -1` *(with `\blur3`)*
* **12 Animation Variants (`BackdropPopVariant`):**
  1. **`hollowExpandingRipple`**: `loop 3–5` staggered hollow shapes (`\1a&HFF&`, `\bord1.5–2`) expanding `0% -> 260%` and fading out behind the sung syllable.
  2. **`solidStampPop`**: solid colored shape pops `0% -> 135% -> 110%` behind the syllable and fades cleanly.
  3. **`doubleRingShockwave`**: 2 concentric ripples offset by `90 ms` with `\blur1.5`.
  4. **`rotatingShapeBloom`**: shape expands `20% -> 180%` while rotating `\frz0 -> \frz120` and fading.
  5. **`popAndHold`**: pops in at syllable start and holds behind the syllable until line end.
  6. **`preSyllableAnticipation`**: spawns `150 ms` *before* syllable hit (`presyl`), shrinking inward onto `($scenter, $smiddle)` right as the syllable activates.
  7. **`glowingUnderlineBar`**: animated underline bar beneath the active syllable expanding `0% -> 100%` width over `kdur` (with `\blur2`).
  8. **`brushstrokeWipe`**: tapered ink/paint slash behind the syllable revealed left-to-right via `\clip`.
  9. **`lensFlareGlint`**: diagonal cross-star glint flashing briefly at the top-right corner of the syllable (`\frz0 -> \frz45`).
  10. **`equalizerBars`**: 3–5 mini vertical `\p1` bars pulsing behind/beneath the active syllable.
  11. **`spotlightBeam`**: soft angled translucent pillar (`\alpha&HB8&\blur4`) sweeping behind the active syllable.
  12. **`auraFlameBackdrop`**: flickering `\fscx`/`\fscy` flame/bloom silhouette pulsing behind the syllable.

---

## 9. Event Budget, Complexity Guardrails & 100+ One-Click Preset Gallery

* **Hard Cap:** Enforce a safe per-line ceiling (**max 600 emitted events/line** across all 5 slots combined) by automatically scaling down vertical gradient bands (`8 -> 4`) or particle/ripple loop counts when heavy options are stacked simultaneously.
* **Complexity Tagging:** Any preset using vertical `\clip` gradients + per-character detach, glitch slices, or `> 80` events/line is automatically badged **Heavy FX** (and handled by `19l`'s `.sup`/`.vtt` flatten guard).
* **100+ One-Click Curated Presets:** Expand `KaraokeAnimationPreset.curated` from 36 to **100+ curated presets** across **10 categories** (*Clean Broadcast*, *Magical Girl / Sparkle*, *Shonen Action*, *Neon / Cyber / Glitch*, *Romance / Petals*, *Retro / Kinetic Pop*, *3D Perspective*, *Minimalist*, **Pop-Off & Fall**, and **Gradients & Hollow Glow**), all using `19g`'s existing lazy `Cache/karaoke_previews/` `libass` thumbnail cache (rendered lazily on demand as the user filters/scrolls—never eagerly rendering all 100 at launch).