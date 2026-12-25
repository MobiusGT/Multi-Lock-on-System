# Karaoke Effects Library Reference (Milestone 19g)

Distilled, self-contained specification for MLS's 4-slot no-code Karaoke Effects Engine, 12 original CC0 `\p` vector shapes, 7 particle motion paths, 36 curated presets, and `libass`-backed thumbnail preview cache.

---

## 1. 4-Slot Composable Architecture

Every preset in the library is composed strictly from 4 orthogonal, Codable slots (backward-compatible with `19d-2` `KaraokeAnimation` where `particleLayer == nil` and `fillMode == .sweep`):

1. **Line Entrance & Exit (`LineEffect`, 12 options):**
   - Existing 6: `softFade`, `blurFocusPull`, `trackingExpand`, `scalePopIn`, `slide` (L/R/U/D), `curtainWipe` (`\clip`).
   - New 6:
     - `splitCharStagger`: per-character `\t` fade + vertical offset staggered by `25–45 ms/char`.
     - `flip3D`: `\frx90` (or `\fry90`) -> `\t(\frx0)` perspective unfold.
     - `dropBounce`: `\move(x, y-36, x, y)` + overshoot `\fscx112\fscy88` -> `\fscx100\fscy100`.
     - `typewriterReveal`: stepped `\clip` snapping across character x-extents.
     - `diagonalWipe`: stepped `\clip` sweep or `\fax`/`\fay` angled wipe across line bounds.
     - `splitHalfConverge`: left half slides from `x - 40`, right half from `x + 40` to center.

2. **Syllable Fill (`SyllableFillMode`, 6 options):**
   - `instant` (`\k`), `smoothSweep` (`\kf`), `outlineLead` (`\ko`).
   - `verticalGradient`: 4–6 stacked `\clip(x0, yBand, x1, yBandNext)` horizontal bands interpolating primary -> secondary color (pure `\clip`, zero `\p` overhead).
   - `dualLayerGlow`: base sharp layer + lower layer with `\blur4\3a&H80&` pulsing during active `\kf`.
   - `reverseFade`: active syllable starts bright and softly fades to secondary color over `kdur`.

3. **Active-Syllable Beat (`SyllableBeat`, 13 options):**
   - Existing 8 (`scalePop`, `glowSurge`, `colorFlash`, `letterSpacingBreathe`, `gentleTilt`, `bounceHop`, `waveRipple`, `dimUnsung`).
   - New 5:
     - `elasticSquashStretch`: 3-phase `\t` (`\fscx118\fscy84` -> `\fscx94\fscy108` -> `\fscx100\fscy100`).
     - `shakeJitter`: 4–6 rapid micro-`\move` offsets (`±2–4 px`) during active `kdur`.
     - `spin3D`: `\t(0, kdur, \fry360)` (or `\frx360` at high intensity).
     - `ghostAfterimage`: emits 1 duplicate trailing layer (`\alpha&H90&\blur2\t(\fscx130\fscy130\alpha&HFF&)`) anchored at syllable center.
     - `rainbowHueCycle`: 4-segment `\t` cycling `\1c` through vivid HSV-spaced ASS `&HBBGGRR&` stops.

4. **Vector Particle / Trail Layer (`KaraokeParticleLayer`, optional):**
   - Parameters: `shape` (12 shapes), `path` (7 motion paths), `density` (`0.25...1.0`, hard-capped at **max 12 particles/syllable** and **max 400 total particle events/line** so `libass` stays 120 Hz-safe), `scale` (`0.5...2.0`, resolution-scaled against `PlayResY / 720.0` so 720p/1080p/4K match visually), `primaryColor` (`&HBBGGRR&`), `accentColor` (`&HBBGGRR&`).

---

## 2. 12 Original CC0 `\p1` Vector Shapes

All coordinates are centered around `(0, 0)` in a nominal `20x20` unit box (at `\p1`, scaled cleanly via `\fscx`/`\fscy` × `(PlayResY / 720.0)`):

| Shape | ASS `\p1` Drawing String |
| :--- | :--- |
| **4-Point Sparkle** | `m 0 -10 b 1 -2 2 -1 10 0 b 2 1 1 2 0 10 b -1 2 -2 1 -10 0 b -2 -1 -1 -2 0 -10` |
| **5-Point Star** | `m 0 -10 l 3 -3 l 10 -3 l 4 2 l 6 9 l 0 5 l -6 9 l -4 2 l -10 -3 l -3 -3` |
| **Heart** | `m 0 9 b -10 2 -12 -6 -6 -9 b -2 -11 0 -7 0 -4 b 0 -7 2 -11 6 -9 b 12 -6 10 2 0 9` |
| **Sakura Petal** | `m 0 10 b -7 4 -9 -4 -4 -10 l 0 -6 l 4 -10 b 9 -4 7 4 0 10` |
| **Bokeh Circle** | `m 0 -10 b 6 -10 10 -6 10 0 b 10 6 6 10 0 10 b -6 10 -10 6 -10 0 b -10 -6 -6 -10 0 -10` |
| **Music Note** | `m -3 8 b -7 8 -9 5 -8 2 b -7 0 -3 -1 -1 1 l -1 -10 l 7 -8 l 7 -4 l 1 -6 l 1 5 b 1 7 -1 8 -3 8` |
| **Diamond** | `m 0 -10 l 7 0 l 0 10 l -7 0` |
| **Feather** | `m 0 -10 b 6 -5 7 3 0 10 b -7 3 -6 -5 0 -10` |
| **Ember** | `m 0 -10 b 4 -4 6 2 3 8 b 1 10 -1 10 -3 8 b -6 2 -4 -4 0 -10` |
| **Lightning** | `m 2 -10 l -6 1 l 0 1 l -2 10 l 6 -1 l 0 -1` |
| **Bubble** | `m 0 -9 b 5 -9 9 -5 9 0 b 9 5 5 9 0 9 b -5 9 -9 5 -9 0 b -9 -5 -5 -9 0 -9` *(emit with `\1a&HC0&\3c&HFFFFFF&\bord1.5`)* |
| **Confetti** | `m -6 -3 l 6 -3 l 5 3 l -5 3` |

---

## 3. 7 Particle Motion Paths (Deterministic Seeded)

Use a deterministic hash of `(lineIndex, syllableIndex, particleIndex)` so exports and previews are 100% reproducible:

1. **`orbitingAura`**: `\pos(sx + r, sy)\org(sx, sy)\t(\frz360)` with `\fad(100, 180)`.
2. **`risingFloat`**: `\move(sx + dx, sy + 6, sx + dx*1.4, sy - 42)` with gentle `\frz` drift and `\fad(80, 220)`.
3. **`fallingDrift`**: `\move(sx + dx, sy - 34, sx + dx + 18, sy + 28)` with `\frz` sway and `\fad(100, 200)`.
4. **`radialBurst`**: `\move(sx, sy, sx + cos(a)*R, sy + sin(a)*R)` bursting outward from syllable center over `300–550 ms`.
5. **`syllableTrail`**: staggered spawn along `[sylLeft ... sylRight]` during active `kdur`, fading behind the sweep head.
6. **`sineRibbon`**: 3-step or paired `\move` drifting horizontally across the syllable with alternating `±12 px` vertical sine offsets.
7. **`twinkleHalo`**: stationary around syllable perimeter with pulsing `\t(\fscx135\fscy135)` -> `\t(\fscx60\fscy60)` + `\blur2`.

---

## 4. Curated Preset Gallery (36 Presets Across 8 Categories)

Tag every preset with a `ComplexityBadge`:
- **Light** (1–2 events/line, 0 particles; `.sup`/`.vtt` safe)
- **Medium** (per-syllable beats or light trails, <= 80 events/line)
- **Heavy FX** (dense `\p` particles, 3D spins, or stacked gradient + trails; > 80 events/line)

Categories (4–5 presets each, 36 total):
1. **Clean Broadcast** (4): Classic Smooth Sweep, Crisp Outline Lead, Soft Broadcast Fade, Dual-Tone Minimal.
2. **Magical Girl / Sparkle** (5): Starlight Trail, Prism Sparkle Burst, Dreamy Heart Float, Ribbon Twinkle, Crystal Halo.
3. **Shonen Action** (5): Impact Pop & Shake, Ember Surge, Lightning Strike, Kinetic Drop Bounce, Afterimage Dash.
4. **Neon / Cyber / Glitch** (5): Cyber Glow Sweep, Neon Diamond Orbit, Glitch Jitter, Hologram 3D Flip, Synthwave Gradient.
5. **Romance / Petals** (5): Falling Sakura, Gentle Bokeh Drift, Soft Feather Float, Warm Heartbeat, Sunset Vertical Gradient.
6. **Retro / Kinetic Pop** (4): Elastic Arcade Hop, Confetti Party, Bubble Pop, Rainbow Wave.
7. **3D Perspective** (4): 3D Card Flip, Spinning Lyric, Perspective Curtain, Diagonal Stage Reveal.
8. **Minimalist** (4): Typewriter Focus, Split-Half Converge, Tracking Breathe, Quiet Reverse Fade.

---

## 5. Two-Tier Preview & Cache Contract (120 Hz-Safe)

- **Cache Location:** Disposable `Cache/karaoke_previews/<preset-id>-<palette-hash>/` marked `isExcludedFromBackup = true` (cleared automatically by **Clear All Job Cache**, never inside `Projects/`).
- **Grid Card Thumbnails:**
  - Deterministic 1.5 s sample cue (`"Ka-ra-o-ke"`) rendered at `320x90` via PsychoFrame's headless `rasterizeASSBitmaps` off the main thread with a bounded concurrency limit (max 2 concurrent renders).
  - Generate **12 frames** (125 ms step = 8 fps, or 16 frames at ~11 fps) as lightweight `CGImage`/PNG tiles.
  - **Idle state:** display the peak-beat frame (frame index `6`) statically—zero timers, zero CPU/GPU work while scrolling.
  - **Hover / Selected state:** advance the cached frames smoothly on a single lightweight timer scoped ONLY to the currently hovered/selected card.
- **Single Live Preview Stage:** Clicking any preset (or tweaking any of the 4 slots/colors/eyedropper) updates ONE looping PsychoFrame `.inMemoryLibassHotReload` player over the active episode video frame (or clean dark backdrop if no video is loaded).