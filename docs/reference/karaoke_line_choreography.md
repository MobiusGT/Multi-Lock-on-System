# Karaoke Line Choreography & Categorized Effects Reference (Milestone 19i)

Distilled specification extending MLS's `19h` 5-slot Karaoke Effects Engine with **asymmetric whole-line entrances/exits**, **`preline`/`postline` lead-in/lead-out padding**, **whole-line vs. cascade orders**, **paired translation/kanji track sync**, **alternating & 2-row dual-lane staging**, **easing curves**, **geometric `\clip` masks & kinetic exits**, and **full category organization** across all 5 slots and the 120+ preset gallery.

---

## 1. Asymmetric Entrance & Exit (`LineChoreographyConfig`)

Replace mirrored-only line entry/exit with independent `entrance` and `exit` specs (100% backward-compatible Codable decode for `19d-2`, `19g`, and `19h` `KaraokeAnimation` values where `choreography == nil`):

* **`LineTransitionSpec` (used independently for `entrance` and `exit`):**
  * `effect`: any of the Line Entrance/Exit effects (26 from `19h` + 12 new masks/kinetic exits below = **38 total**).
  * `direction`: `auto`, `left`, `right`, `up`, `down`, `centerOut`, `edgesIn`.
  * `durationMs`: `100...1200` (default `350 ms`).
  * `easing`: `EasingCurve` (Section 4).
  * `intensity`: `0.0...1.0` (default `0.65`).
  * `unit`: `CascadeUnit` (`wholeLine`, `perWord`, `perSyllable`, `perCharacter`).
  * `order`: `CascadeOrder` (`leftToRight`, `rightToLeft`, `centerOut`, `edgesIn`, `seededRandom`).
  * `staggerMs`: `15...80` (default `30 ms`, ignored when `unit == .wholeLine`).
* **Symmetry Toggle in UI:** Default **Linked** for 1-click simplicity; toggle **Independent Entrance & Exit** to customize each side separately.

---

## 2. Pre-Line Lead-In & Post-Line Lead-Out (`preline` / `postline`) & Collision Guard

Allows the entire line to arrive cleanly *before* syllable 1 starts singing and exit *after* the last syllable finishes:

* **Fields:** `leadInMs: Int` (`0...1000`, default `350`), `leadOutMs: Int` (`0...1000`, default `350`), `collisionMode: LineCollisionMode` (`.clampToGap`, `.allowCrossfadeInDualRow`).
* **Emission Window:**
  * Effective start: `effectiveStart = max(0, line.startMs - clampedLeadInMs)`
  * Effective end: `effectiveEnd = line.endMs + clampedLeadOutMs`
  * Active karaoke `\k`/`\kf`/`\ko` tags are automatically prefixed with an empty `{\k<clampedLeadInCs>}` lead-in span so syllable 1 still hits at the exact original `line.startMs`.
* **Automatic Gap-Clamping Algorithm (Single-Lane Mode):**
  * Given sorted lines in the same track/lane, let `gapBefore = line.startMs - prevLine.endMs` and `gapAfter = nextLine.startMs - line.endMs`.
  * Reserve at least `20 ms` (2 cs) clearance:
    * `clampedLeadInMs = min(leadInMs, max(0, (gapBefore - 20) / 2))`
    * `clampedLeadOutMs = min(leadOutMs, max(0, (gapAfter - 20) / 2))`
  * When **Dual-Row Staging** is enabled, odd and even lines occupy separate lanes (`gapBefore`/`gapAfter` are computed against `index - 2` / `index + 2`), allowing Line `i + 1` to enter smoothly while Line `i` finishes singing.

---

## 3. Whole-Line Unit vs. Cascade Order

* **`CascadeUnit`:**
  1. **`wholeLine`**: Entire line moves/fades/masks as one rigid unit (single event when no per-syllable beat/gradient requires splitting).
  2. **`perWord`**: Splits on whitespace boundaries; each word staggers by `staggerMs`.
  3. **`perSyllable`**: Uses `CueKaraoke` syllable spans; each syllable staggers by `staggerMs`.
  4. **`perCharacter`**: Uses grapheme clusters; each glyph staggers by `staggerMs`.
* **`CascadeOrder`:**
  1. `leftToRight`: `0, 1, 2, ..., n-1`
  2. `rightToLeft`: `n-1, ..., 1, 0`
  3. `centerOut`: sorted by `abs(i - (n - 1) / 2.0)` ascending
  4. `edgesIn`: sorted by `abs(i - (n - 1) / 2.0)` descending
  5. `seededRandom`: deterministic Fisher-Yates shuffle seeded by `(lineIndex, effectHash)`

---

## 4. Easing / Acceleration Curves (`\t(t1, t2, accel, ...)`)

Map `EasingCurve` directly to ASS `\t` acceleration exponents (and 2-stage `\t` for spring overshoot):

| `EasingCurve` | ASS `\t` Implementation | Visual Feel |
| :--- | :--- | :--- |
| `linear` | `\t(t1, t2, 1.0, ...)` | Constant speed |
| `easeOutSnap` | `\t(t1, t2, 0.4, ...)` | Fast start, crisp broadcast settle |
| `easeInRush` | `\t(t1, t2, 2.4, ...)` | Slow build, fast exit rush |
| `gentleDecel` | `\t(t1, t2, 0.6, ...)` | Smooth ballad deceleration |
| `springOvershoot` | 2-stage `\t(t1, tMid, 0.45, overshoot)\t(tMid, t2, 0.7, rest)` | Elastic anime OP snap |

---

## 5. Alternating Entry, 2-Row Dual-Lane Staging & Paired Song Lines

* **`AlternatingStagingMode`:**
  1. **`none`**: All lines use the configured direction and baseline `y`.
  2. **`alternateSides`**: Odd lines (`index % 2 == 0`) enter from `left` (or configured side) and even lines enter from `right` (mirrored horizontal direction), with optional `mirrorExit` toggle.
  3. **`alternateTopBottom`**: Odd lines enter from top (`up`), even lines from bottom (`down`).
  4. **`dualRowStaging`**: Alternates odd/even lines across two vertical lanes (`yLaneA = baseY`, `yLaneB = baseY ± round(fontSize * 1.25)` respecting `\an` top/bottom margin direction) with alternating horizontal entry (`left` vs. `right`) and collision-safe crossfades.
* **Paired Song-Line Sync (`PairedTrackSyncMode`):**
  * Applies to paired non-`\k` lines inside the same Song Block (e.g., `English - OP` / `English - ED` or Kanji paired with `OP Romanji` / `ED Romanji`):
  * `off`: Paired tracks stay untouched.
  * `mirrorExact`: Paired lines receive the exact same `LineChoreographyConfig` entrance/exit, `leadInMs`/`leadOutMs`, and alternating direction.
  * `softComplementary`: Paired lines inherit `leadInMs`/`leadOutMs` and timing, using a clean complementary Soft Fade + Gentle Slide (never applying heavy glitch/shatter exits to translation text).
* **Song-Level Inheritance + Per-Line Chorus Override:**
  * Store default `LineChoreographyConfig` on the Song Block (carried across episodes via `SeasonThemeTemplateEngine`), with optional `lineChoreographyOverrides: [UUID: LineChoreographyConfig]` for climax/chorus lines.

---

## 6. 12 New Geometric `\clip` Masks & Signature Kinetic Exits (38 Total Line Effects)

Added to `19h`'s 26 line effects:

### Geometric `\clip` / `\iclip` Mask Reveals (5)
1. **`centerOutSplitCurtain`**: `\clip(cx, y0, cx, y1)` -> `\t(\clip(x0, y0, x1, y1))` opening symmetrically from line center (closing inward on exit).
2. **`diagonalKatanaSlash`**: Vector `\clip(m ...)` angled `25°` slashing cleanly across the line bounding box.
3. **`venetianBlinds`**: 4 synced horizontal `\clip` slats expanding from `0` height to full band height.
4. **`irisCircleExpand`**: Vector `\clip(m ...)` circular mask expanding from `($center, $middle)` outward past line corners (collapsing inward on exit).
5. **`movingSpotlightWindow`**: Translucent base line + bright `\clip` window sweeping across the line on entrance/exit.

### Signature Whole-Line Kinetic Exits (7)
6. **`whipPanBlur`**: Rapid `\move(x, y, x ± 140, y)` + `\fscx165\blur6\alpha&HFF&` with `easeInRush`.
7. **`shatterScatterOut`**: Per-character deterministic radial `\move` + `\frz±95` + `\fscx40\fscy40\alpha&HFF&`.
8. **`gravityCurtainDrop`**: Whole line (or staggered chars) drops `y -> y + 85` with `easeInRush` + fade.
9. **`smokeMistEvaporate`**: `\blur0 -> \blur14`, `\fsp0 -> \fsp10`, gentle upward `\move(x, y, x, y - 28)` + `\alpha&HFF&`.
10. **`glitchTearSnapOut`**: 3 horizontal `\clip` slices jerk `±18 px` horizontally for `90 ms` then vanish.
11. **`pageTurnFold3D`**: Sets `\org(lineLeft, lineMid)` (or `lineRight`) and rotates `\fry0 -> \fry90\alpha&HFF&`.
12. **`chromaticSplitExit`**: Cyan (`&HFFFF00&`) and magenta (`&HFF00FF&`) ghost layers split `±22 px` apart while fading out.

---

## 7. Full Category Organization (All 5 Slots + 120+ Preset Gallery)

Organize **every slot picker** and the **curated preset gallery** into collapsible, searchable categories with **Favorites** (`★`) and **Recently Used** pinning (persisted in `UserDefaults`, outside SwiftData):

* **Slot 1 — Line Entrances & Exits (7 Categories):**
  1. *Fades & Focus* (`softFade`, `blurFocusPull`, `blurDissolveExit`, `smokeMistEvaporate`, `filmBurnFlicker`)
  2. *Slides & Whip-Pans* (`slide`, `shearSkewSlide`, `whipPanBlur`, `splitHalfConverge`, `gravityCurtainDrop`)
  3. *Wipes & Geometric Masks* (`curtainWipe`, `curtainSplitCenter`, `centerOutSplitCurtain`, `diagonalWipe`, `diagonalKatanaSlash`, `blindsVenetian`, `venetianBlinds`, `irisCircleExpand`, `movingSpotlightWindow`, `typewriterReveal`)
  4. *Scale & Elastic Pop* (`scalePopIn`, `zoomOutSlam`, `dropBounce`, `elasticAccordion`, `trackingExpand`, `mosaicTileReveal`)
  5. *3D Perspective & Shear* (`flip3D`, `carouselArc3D`, `pageTurnFold3D`, `mirrorReflection`, `tornadoVortex`)
  6. *Stagger & Kinetic Scatter* (`splitCharStagger`, `scatterAssemble`, `shatterScatterOut`, `freezeShatter`)
  7. *Glitch & Optical Exits* (`vhsTrackingWarp`, `glitchTearSnapOut`, `chromaticSplitExit`)
* **Slot 2 — Syllable Fills & Sweeps (4 Categories):**
  1. *Classic Timing* (`instant`, `smoothSweep`, `outlineLead`, `reverseFade`, `halftonePopFill`)
  2. *Multi-Color Gradients* (`verticalGradient`, `horizontalLine`, `horizontalPerSyllable`, `perCharacterStep`)
  3. *Glow & Optical Sweeps* (`dualLayerGlow`, `glossLightSweep`, `chromaticSplitSweep`, `dualBorderNeonTube`, `laserScanline`)
  4. *Guides & Cutouts* (`centerOutWipe`, `liquidFill`, `spotlightCutout`, `bouncingBallGuide`, `calligraphyBrushReveal`)
* **Slot 3 — Active-Syllable Beats (5 Categories):**
  1. *Pop & Return / Scale* (`scalePop`, `crispScalePop`, `popWhiteBorderFlash`, `elasticOvershoot`, `popGlowHalo`, `tiltPop`, `perCharacterWavePop`, `squashPop`, `heartbeatDoublePulse`, `rubberBandStretch`)
  2. *Glow & Hollow Outline* (`glowSurge`, `softDissolveHollow`, `flashFlareToHollow`, `popPlusHollow`, `neonPulseHollow`, `lingerPostSyllable`, `inkBleedBloom`, `dimUnsung`, `fadeSung`)
  3. *Pop-Off & Fall* (`detachOnly` & `twoLayerLeaveBehind` × 6 physics variants)
  4. *Kinetic Motion & Wave* (`bounceHop`, `gentleTilt`, `letterSpacingBreathe`, `waveRipple`, `pendulumSwing`, `typeJumpHold`, `motionEchoRibbon`, `wobbleJello`, `spin3D`)
  5. *Color, Strobe & Glitch* (`colorFlash`, `rainbowHueCycle`, `shakeJitter`, `glitchSlice`, `strobeFlash`, `verticalSplitSnap`, `ghostAfterimage`)
* **Slot 4 — Vector Particles (`\p1`):**
  * **Shapes (4 Categories):** *Celestial & Magic* (4-pt Sparkle, 5-pt Star, Crescent Moon, Diamond) · *Nature & Petals* (Sakura Petal, Feather, Snowflake, Raindrop, Butterfly) · *Action & Energy* (Ember, Flame Wisp, Lightning, Pixel Square) · *Geometric & Festive* (Heart, Bokeh Circle, Music Note, Bubble, Confetti).
  * **Paths (3 Categories):** *Orbital & Halo* (`orbitingAura`, `twinkleHalo`, `sineRibbon`) · *Drift & Flow* (`risingFloat`, `fallingDrift`, `snowfallDrift`, `matrixRain`) · *Burst & Trail* (`radialBurst`, `syllableTrail`, `fireworksBurst`, `cometStreak`).
* **Slot 5 — Behind-Syllable & Line Backdrops (`Layer 0`, 3 Categories):**
  1. *Shape Ripples & Stamps* (`hollowExpandingRipple`, `solidStampPop`, `doubleRingShockwave`, `rotatingShapeBloom`, `popAndHold`, `preSyllableAnticipation`)
  2. *Underlines & Brushstrokes* (`glowingUnderlineBar`, `brushstrokeWipe`)
  3. *Light, Glow & Equalizer* (`lensFlareGlint`, `equalizerBars`, `spotlightBeam`, `auraFlameBackdrop`)
* **Curated One-Click Gallery (`120+` Presets across 12 Categories + Favorites / Recent):**
  * Add 2 new categories (*Whole-Line Choreography & Dual-Row* and *Asymmetric Cinema*, ~20 curated presets) to `19h`'s 10 categories.

---

## 8. Event Budget & 120 Hz Guardrails

* Maintain the hard `<= 600` events/line cap across all 5 slots + whole-line choreography combined.
* Keep `ASSExporter` byte-identical to all golden fixtures when no karaoke styles/animations/blocks are present.
* Keep `Cache/karaoke_previews/` strictly lazy (never eagerly rasterize 120+ thumbnails at startup).