# Karaoke Signature FX, Multi-Ghost Kinetics & Line-to-Line Transitions Reference (`19n` / `S-130`)

> **Target Milestone:** `19n` (`S-130`)  
> **Depends On:** `19j` (`CompositeVectorIcon`, Multi-Vocalist Styling), `19k` (Audio-Reactive FX), `19l` (Anime-Genre Pack & `libass` Compatibility Gate)  
> **Core Constraint:** 100% mpv / IINA `libass` safe inside muxed `.mkv` files — **zero** animated vector `\clip` inside `\t(...)`, hard cap `<= 600` ASS dialogue events per karaoke line, deterministic seeded PRNG per `(lineIndex, syllableIndex)`, and 100% backward-compatible `Codable` decoding for `19d-2`–`19l` projects.

---

## 1. Architecture & `libass` Safety Contract

1. **Zero Animated Vector `\clip`:** All reveals, slashes, and curtains use rectangular `\clip(x1,y1,x2,y2)` (which `libass` animates natively inside `\t(...)` with zero frame-time cliff) or layered `\p1` vector masks/overlays.
2. **Event Budget Guardrail (`<= 600` events/line):**
   - `KaraokeLineAnimator` computes a per-line event budget before emitting particles, multi-ghosts, or micro-jitter frames.
   - If `syllableCount * perSyllableEvents + lineTransitionEvents > 600`, `KaraokeLineAnimator` deterministically scales down secondary particle count / jitter step frequency while preserving primary syllable readability and transition timing.
3. **Deterministic Seeded PRNG:** Every scatter, wind drift, mist dispersion, and spark angle uses a deterministic `SplitMix64` seed derived from `(songBlockID, lineIndex, syllableIndex, effectID)` so exports and live previews are 100% byte-reproducible.
4. **Backward Compatibility & Undo:**
   - All new fields on `KaraokeAnimationConfig` decode with `decodeIfPresent(...) ?? .none` defaults.
   - All UI edits in `KaraokeCustomizerView` commit in a single atomic `⌘Z` undo step and respect `CueLockFlags`.

---

## 2. Signature Fansub Karaoke FX Catalog

Each effect registers in `KaraokeAnimationLibrary` with full parameter controls in `KaraokeCustomizerView` and composes cleanly with `19j` Multi-Vocalist palettes and `19k` Audio-Reactive modulation.

### 2.1 3D & Camera Choreography
| ID | Name | ASS / `libass` Implementation | Key Parameters |
| :--- | :--- | :--- | :--- |
| `seesaw3D` | **3D Seesaw / Teeter-Totter** | Whole-line `\org(lineCenterX, lineCenterY)` with oscillating `\fry` (`-28° ↔ +28°`) synced to syllable cadence or song BPM so left/right edges alternate toward the viewer. | `maxAngle` (`10°–40°`), `oscillationMode` (`perSyllable` / `bpmBeat`) |
| `doubleFlipVanish720` | **3D Backward Double-Flip Vanish (`720°`)** | On syllable end, `\t(t1, t2, \frx720\fscx0\fscy0\alpha&HFF&)` flips each syllable backward through 2 full rotations while shrinking and fading out. | `rotations` (`1` / `2`), `axis` (`frx` / `fry`), `durationMs` |
| `cameraBeatPulse` | **Whole-Line Camera Beat Pulse** | Every active syllable triggers a synchronized whole-line `\t` bump (`\fscx108\fscy108` → `100%`), optionally scaled by `19k` vocal RMS loudness or syllable duration. | `pulseScale` (`103%–120%`), `audioReactive` (`Bool`) |
| `carouselOrbit3D` | **3D Carousel / Pendulum Orbit** | Staggered `\fry` + subtle depth `\fscx`/`\fscy` arc across syllables as the active syllable passes center stage. | `arcAngle`, `depthScale` |
| `dominoWaveFlip` | **Domino Wave Flip** | Syllables flip `360°` sequentially (`\frx` or `\fry`) like stadium cards on line entry or exit. | `axis`, `staggerMs` |

### 2.2 Multi-Ghost Kinetics & Aura Detachment
| ID | Name | ASS / `libass` Implementation | Key Parameters |
| :--- | :--- | :--- | :--- |
| `growingGlowWake` | **Slide-In + Growing-Glow Faded Wake** | Line glides onto screen via `\move`; each sung syllable spawns a Layer-0 enlarged (`\fscx135\fscy135`), blurred (`\blur6`), semi-transparent halo duplicate that swells outward/downward and dissolves. | `wakeScale`, `wakeBlur`, `driftY` |
| `ghostLaunchDirectional` | **Directional Ghost Launch (4 Modes)** | Spawns faded blurred duplicates on syllable trigger: **(a) Single Diagonal** (`NE`/`NW`/`SE`/`SW`), **(b) Dual Vertical Split** (Up + Down), **(c) 4-Way X-Diagonal Burst** (`NE`+`NW`+`SE`+`SW`), **(d) 8-Way Starburst**. | `mode`, `distancePx`, `blur`, `fadeMs` |
| `chromaticFanSplit` | **3-Way Chromatic Fan Split** | Active syllable splits into 3 colored ghosts fanning leftward along selectable angles (**Narrow `8/9/10 o'clock`** or **Wide `7/9/11 o'clock`**) while fading out. Default triad: Pastel Red (`&H8C8CFF&`), Pastel Green (`&H9CFF9C&`), Pastel Blue (`&HFFBA8C&`). | `fanSpread` (`narrow`/`wide`), `direction` (`left`/`right`), `triadColors[3]` |
| `detachingLetterAuras` | **Detaching Letter "Auras"** | Splits active syllable per character; semi-transparent blurred letter ghosts peel off one character at a time and drift off the left/top/right screen edge at staggered heights. | `exitEdge`, `staggerMs`, `verticalJitterPx` |
| `spiralVortexPeel` | **Spiral Vortex Peel-Off** | Detached character ghosts follow a piecewise 2-segment `\move` + `\frz360` outward spiral before fading. | `radiusPx`, `spinDeg` |
| `mirrorFloorReflection` | **Mirror Floor Reflection** | Layer-0 vertically inverted (`\frx180`) translucent reflection anchored beneath the baseline that pulses `\blur` and `\alpha` on active syllables. | `offsetY`, `opacity` |
| `echoStrobeTrail` | **Echo Strobe Trail** | Emits 3 time-staggered fading copies (`+40 ms`, `+80 ms`, `+120 ms`) trailing behind moving or popping syllables. | `echoCount` (`2–4`), `stepMs` |

### 2.3 Outline, Elastic & Collision Physics
| ID | Name | ASS / `libass` Implementation | Key Parameters |
| :--- | :--- | :--- | :--- |
| `hollowOutlineFill` | **Heavy Outline Fill-On-Sing** | Unsung lyrics render hollow (`\1a&HFF&`, thick `\bord4+`) and snap/fill solid (`\1a&H00&`) during the active syllable. | `afterSing` (`stayFilled` / `returnHollow`), `outlineWidth` |
| `verticalRubberStretch` | **Vertical Rubber Stretch & Return** | Active syllable stretches vertically (`\fscy160–220`) with optional volume-preserving horizontal squeeze (`\fscx85`), then snaps elastically back to `100%`. | `stretchY`, `preserveVolume` (`Bool`) |
| `slingshotDipBurst` | **Slingshot Dip & Viewer-Burst** | Active letters dip downward first (`+12 px` anticipation), then slingshot upward and surge toward the viewer (`\fscx210\fscy210\alpha&HFF&`) while leaving a faded anchor copy at baseline. | `dipPx`, `burstScale`, `anchorAlpha` |
| `rotatingMergeBackground` | **Rotating Merge-Into-Background** | Foreground active syllable spins (`\frz`/`\fry`) down into an anchored background duplicate of the same syllable. | `spinAxis`, `startScale` |
| `dropInCollisionExplode` | **Off-Screen Drop-In Collision + Explosion + Rotate Out** | Unsung base sits as dark silhouette with soft rim glow; each syllable flies/rotates in from off-screen, collides with the dark base at `t_start`, triggers a bright flash + `\p1` spark burst, and rotates away. | `entryOrigin`, `sparkCount`, `rimColor` |
| `bouncingGuidePushDown` | **Interactive Bouncing Ball Push-Down** | Cross-wired with `19l` bouncing guides (ball, Capture Orb, wand, custom SVG/PNG): when the guide lands on a syllable at `t_start`, the syllable physically depresses (`\move` `+8 px` + `\fscy88` squash) and springs back as the guide lifts off. | `depressionPx`, `squashPercent` |

### 2.4 Particles, Mist & Fansub Emblem Framing
| ID | Name | ASS / `libass` Implementation | Key Parameters |
| :--- | :--- | :--- | :--- |
| `windSweptStardust` | **Wind-Swept Stardust / Bokeh Stream** | Luminous `\p1` 4-point stars and soft `\blur` bokeh glints drift leftward along curved sinusoidal wind paths across the active syllable and stacked lines, paired with an active-syllable glow flare. | `windSpeed`, `density`, `bokehColor` |
| `syllableToMist` | **Syllable-to-Mist Dissolution (6 Variations)** | Active syllable disperses via `\blur` + `\fsp` expansion + `\p1` micro-clouds into 6 built-in themes: **Vapor/Smoke**, **Sakura Petal**, **Frost/Snowflake**, **Ember/Ash**, **Starlight Dust**, **Water Droplet**. | `mistTheme` (6 enum cases), `driftDirection`, `density` |
| `driveParticleSurge` | **Solar / Crimson Drive Particle Surge** | Dense vertical/radial columns of soft glowing translucent `\p1` energy spheres billowing upward and downward around the active syllable while sung syllables dim behind. Legally safe presets: **Solar Drive** (Emerald), **Crimson Drive** (Crimson-Orange), **Trans-Aura** (Gold), plus full custom color. | `drivePreset`, `customColor`, `columnHeightPx` |
| `emblemBannerFrame` | **Decorative Line Banner Frame & Emblem Rail** | Expanding top/bottom `\p1` accent bars (`\fscx0 → 100`), left- or right-anchored `CompositeVectorIcon` crest (built-in or user-imported SVG/PNG), and optional stitched/beaded bottom rail building piece-by-piece. | `crestSide` (`left`/`right`), `iconID`, `showBeadedRail` |
| `microJitterPop` | **Energetic Micro-Jitter Scale-Down** | Base vertical-gradient syllable hides during its active window while a Layer-2 foreground character pops to `160%` and decays to `100%` with rapid `±1–2 px` vibration and alternating two-tone flash. | `popScale`, `jitterPx`, `flashColor` |

---

## 3. Paired Romaji + Japanese Counter-FX (`SongBlock` Track Coupling)

When a `SongBlock` contains paired tracks (e.g., **Romaji** + **Japanese** / **Kanji**):
1. **Opposing Color Inversion (`pairedColorInversion`):**
   - Track A (Romaji) fills `primaryColor → secondaryColor` while Track B (Japanese) simultaneously fills `secondaryColor → primaryColor`.
2. **Counter-Panning (`pairedCounterPan`):**
   - Track A pans `left → right` (`\move(x - Δ, y, x + Δ, y)`) while Track B pans `right → left` (`\move(x + Δ, y, x - Δ, y)`), creating balanced opposing motion.
3. **Sync Rules:** Coupling is opt-in per `SongBlock` via `KaraokePairedTrackFXConfig` (`Codable`), gracefully no-ops on single-track blocks, and preserves independent vertical lane placement and furigana collision clearance (`19j`).

---

## 4. Line-to-Line Handoff & Whole-Line Screen Entry/Exit Transitions

### 4.1 Line-to-Line Handoff Transitions
When `nextLine.start - currentLine.end <= handoffWindowMs` (default `450 ms`), `KaraokeLineAnimator` pairs outgoing and incoming lines:

1. **Knock-Off Transitions (`8 Directions × 5 Physics`):**
   - **8 Directions:** `left`, `right`, `top`, `bottom`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight`.
   - **5 Physics Modes:**
     - `billiardBump`: incoming line stops cleanly at anchor while outgoing line accelerates off-screen along the impact vector.
     - `dominoTopple`: outgoing line pivots `\frz±90°` around its far corner as it falls off-screen.
     - `slidingPush`: both lines move in locked contact until the outgoing line exits.
     - `springRicochet`: incoming line overshoots by `12 px` and settles back; outgoing line launches with slight counter-spin.
     - `tumbleKnockAway`: outgoing line spins (`\frz±240°`) and arcs downward off-screen.
2. **Slash-Into-Pieces Transition (`slashIntoPieces`):**
   - An angled `\p1` katana/beam flash sweeps across the finished line.
   - The finished line splits via **2–4 stepped rectangular `\clip` bands** (100% `libass`-safe, no vector `\clip` inside `\t`) into offset drifting/fading halves while the incoming line reveals cleanly behind it.

### 4.2 Whole-Line Screen Entry & Exit Transitions
| ID | Name | Entry Behavior | Exit Behavior |
| :--- | :--- | :--- | :--- |
| `conveyorRibbon` | **Conveyor / Ribbon Scroll** | Classic OP/ticker glide from edge with optional motion blur & ghost wake. | Glides out opposite edge with fading wake. |
| `gravitySlamBounce` | **Gravity Slam & Bounce-In** | Drops from above, compresses (`\fscy82`) on landing, springs to `100%`. | Trapdoor drop off bottom edge. |
| `shatterReassembly` | **Shatter-In Reassembly** | Characters fly in from seeded screen edges with `\frz` spin and lock magnetically. | Explodes outward to seeded edges. |
| `cinematicLetterbox` | **Cinematic Letterbox Reveal** | Two thin `\p1` bars open vertically with rectangular `\clip` uncovering the line. | Bars snap shut, clipping line out. |
| `magneticVacuum` | **Magnetic Pull-In / Vacuum Collapse** | Line stretches horizontally (`\fscx180 → 100`) from off-screen edge into place. | Collapses horizontally (`\fscx0`) into a center `\p1` spark. |
| `pageFlipRevolving` | **Page-Flip / Revolving Door Swap** | Incoming line flips `-90° → 0°` via `\frx` in the exact same slot. | Outgoing line flips `0° → 90°` via `\frx` for zero-gap swap. |
| `crossWipeCurtain` | **Cross-Wipe Curtain Swap** | Incoming line rectangular-`\clip` wipes in behind a moving `\p1` light seam. | Outgoing line wipes out immediately ahead of the same light seam. |

---

## 5. Data Model & UI Integration (`MultiLockOnSystemKit` + `MultiLockOnSystem`)

1. **Models (`MultiLockOnSystemKit`):**
   - `KaraokeSignatureFXKind` (enum covering Section 2 effects, `Codable`, `CaseIterable`).
   - `KaraokePairedTrackFXConfig` (`opposingColorInversion`, `counterPanDeltaPx`).
   - `KaraokeLineTransitionConfig` (`entryTransition`, `exitTransition`, `handoffMode`, `knockOffDirection`, `knockOffPhysics`, `slashBandCount`, `handoffWindowMs`).
   - `KaraokePresetLibrary` expands with curated presets combining Section 2–4 FX, pushing total built-in presets past **260+**.
2. **Customizer UI (`KaraokeCustomizerView`):**
   - Add collapsible `FullRowDisclosure` sections for **Signature Kinetics**, **Paired Track Counter-FX** (shown when `SongBlock` has `>= 2` paired tracks), and **Line Entry / Exit & Handoff Transitions**.
   - Live preview in the Karaoke canvas updates immediately and respects `grid-lint.sh`.

---

## 6. Verification & Test Matrix (`19n`)

- **`libass` Safety Gate:** Assert zero `\t(...\clip(m ...))` animated vector clips across every new preset and transition.
- **Event Cap Gate:** Assert `events.count <= 600` on a 24-syllable stress line for every new effect and transition combination.
- **Determinism Gate:** Export the same line twice and assert byte-identical ASS output.
- **Backward Compatibility Gate:** Decode `19d-2`–`19l` JSON fixtures cleanly with zero data loss.
- **Paired Track & Handoff Gate:** Verify opposing colors, counter-pan coordinates, all `8 × 5` Knock-Off vectors, and `2–4` rectangular `\clip` bands on `slashIntoPieces`.