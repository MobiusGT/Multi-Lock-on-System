# Karaoke Pro, Multi-Vocalist & Preset Interchange Reference (Milestones 19j & 19k)

Distilled specification for MLS's **Milestone `19j`** (Multi-Vocalist Multi-Styling, User Preset Creation & Export/Import, Visual Kanji Timer + Multi-Highlight, SVG → `\p1` Importer & On-Video Drag) and **Milestone `19k`** (Tap-to-Time Recording, Pitch-Preserved Scrubbing, BPM/F0 Spectrogram Overlays, and Zero-Code Audio-Reactive FX).

---

## 1. Multi-Vocalist Multi-Styling Inside a Single OP / ED (`19j`)

A single `ImportedKaraokeBlock` / Song Block supports **multiple independent `VocalistStyleProfile` entries** so duets, trios, and idol OPs can style each singer completely differently:

* **Vocalist Binding:** Link each profile to an existing **Character Sheet** character (inheriting name & accent color) or create ad-hoc song roles (*Vocalist A*, *Vocalist B*, *Backing*, *Chorus / Unison*).
* **Full Independent Styling per Vocalist:**
  * Typography (`fontName`, `fontSize`, `bold`, `outline`, `shadow`, `primaryColor`, `secondaryColor`, `outlineColor`).
  * Full 5-slot `KaraokeAnimation` + `LineChoreographyConfig` (e.g., Singer A uses *Sakura Petals + Heart Ripple*, Singer B uses *Neon Glitch + Lightning*).
  * Optional per-vocalist sandboxed Lua 5.1 template override.
* **3 Assignment Granularities (`VocalistAssignment`):**
  1. **Whole Line:** Assign one vocalist profile to an entire lyric cue.
  2. **Mid-Line Syllable (`syllableVocalists: [Int: UUID]`):** Assign different vocalists to individual syllables within the same line for rapid call-and-response or relay singing.
  3. **Unison / Chorus (`unisonVocalistIDs: [UUID]`):** Either uses a dedicated Chorus style profile OR automatically generates a **split-color gradient** combining the active vocalists' primary colors.
* **Automatic Duet & Group Lane Staging:**
  * Detects overlapping/simultaneous vocalists and routes them cleanly to separate vertical lanes (e.g., Vocalist A upper lane, Vocalist B lower lane, Unison centered) with collision-safe `preline`/`postline` lead-ins.
* **Accessibility & Readability:**
  * Optional **color-blind-safe vocalist symbols** (`♦`, `♥`, `♠`, `♣`, `●`, `▲`) prepended to lines or badges per singer.
  * **Grayscale Contrast Check:** Samples luminance of primary/outline colors against the active video frame (or worst-case bright/dark backdrop), flagging WCAG-style low-contrast pairs (also wired into `19o` Pre-Export QC).
* **Season Carryover:** All vocalist profiles and line/syllable assignments carry across Episodes 2–12 via `SeasonThemeTemplateEngine` with per-episode timing offset.

---

## 2. User-Created Karaoke Style Presets & Export/Import (`19j`)

Users can author, organize, export, and import reusable karaoke presets without touching code:

* **Two Preset Scopes (`UserKaraokePreset`):**
  1. **Single Style Preset:** Captures typography + colors + full 5-slot `KaraokeAnimation` + `LineChoreographyConfig` + any referenced custom SVG `\p1` shapes + optional sandboxed Lua template.
  2. **Song Multi-Vocalist Pack:** Captures a complete set of `VocalistStyleProfile` entries + duet lane rules + paired translation/kanji sync settings for an entire OP/ED.
* **Creator & Manager UI:**
  * **Save as Custom Preset…** directly from the Karaoke Customizer or Song Block header (name, category, tags, optional author/notes).
  * **Duplicate, Rename, Edit, Favorite (`★`), Delete** in the Custom tab of `KaraokeAnimationLibraryView`.
* **Portable Export / Import Format (`.mlskaraoke` / `.json`):**
  * Versioned UTF-8 JSON envelope (`schemaVersion: 1`, `appVersion`, `exportedAt`, `presets: [UserKaraokePreset]`, `embeddedCustomShapes: [CustomVectorShape]`).
  * **Export:** Single preset or multi-select bundle via macOS save panel; never embeds copyrighted episode lyrics or media paths.
  * **Import:** Validates schema version, caps file size (`<= 5 MB`) and shape complexity, checks any embedded Lua templates against `CLua51` sandbox rules without auto-executing, and shows an **Import Preview Sheet** with conflict resolution (*Keep Both / Rename*, *Replace Existing*, *Skip*) before committing.

---

## 3. Visual Kanji Timer, Multi-Highlight (`#`) & Furigana Builder (`19j`)

* **Interactive Linking UI:** Side-by-side Kanji line + timed Kana/Romaji source line with automatic reading-group suggestions (pure-Swift kana/mora rules + existing `romanize` helper) and fast keyboard navigation (`←`/`→` adjust boundary, `Return` link & advance, `⌫` undo link).
* **Aegisub Multi-Highlight (`#`) & Sequence Breaks:**
  * Emits standard `karaskel` Multi-Highlight syntax (e.g., `{\k5}明日|あ{\k10}#|し{\k5}#|た`) so multi-mora kanji illuminate syllable by syllable.
  * Supports `!` (force ruby break) and `<` (prevent ruby split) controls.
* **Automatic `-furigana` Style & Ruby Collision Avoidance:**
  * Generates the companion `<Style>-furigana` ASS style (`fontSize * 0.45`, scaled outline/shadow) and shifts overlapping adjacent ruby annotations horizontally so neighboring furigana never collide.

---

## 4. SVG → ASS `\p1` Custom Shape Importer & On-Video Placement Drag (`19j`)

* **Pure-Swift SVG → `\p1` Converter (`SVGToASSVectorConverter.swift`):**
  * Uses `Foundation.XMLParser` (zero external SwiftPM dependencies) to parse `<path d="...">`, `<circle>`, `<ellipse>`, `<rect>`, `<polygon>`, and `<polyline>`.
  * Converts absolute & relative commands (`M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`, `Q/q`, `Z/z`) into ASS `\p1` (`m`, `l`, `b`), normalizing and centering coordinates into a `20×20` box around `(0, 0)`.
  * Enforces a safety cap (`<= 120` segments per shape, simplifying/rejecting overly dense SVGs with a clear error) so `libass` stays 120 Hz-safe.
  * Saved custom shapes appear immediately in **Slot 4 (Particles)** and **Slot 5 (Behind-Syllable Backdrops)** and bundle cleanly inside `.mlskaraoke` exports.
* **On-Video Placement Drag Handles:**
  * Direct drag handles on the Karaoke Live Preview stage to position Song Block baselines (`\pos` / `MarginV`) and adjust Dual-Row / Duet lane vertical spacing visually, committing once on drag-end as a single atomic `⌘Z` step.

---

## 5. Timing Ergonomics & Audio Intelligence (`19k`)

* **Tap-to-Time Spacebar Recording (Hold-and-Release):**
  * Play the active karaoke line at `0.5x`, `0.75x`, or `1.0x`; pressing Spacebar stamps the current syllable's start, releasing stamps its cutoff (or next tap advances immediately), live-updating a transient preview and committing as one atomic `⌘Z` step when recording stops (respecting `CueLockFlags`).
* **Pitch-Preserved Half-Speed Scrub (`0.5x` / `0.75x`) & Keyboard Flow:**
  * Pitch-preserved playback speed toggle (`0.5x`, `0.75x`, `1.0x`) inside the Karaoke spectrogram/waveform panel.
  * Aegisub-inspired single-key/chord shortcuts (registered in `KeyboardShortcutsCatalog` with zero global collisions): play active syllable, play 500 ms before/after boundary, nudge active divider ±10 ms / ±50 ms, and commit-and-advance to next line.
* **BPM Beat-Grid & Vocal Pitch (F0) Contour Overlay:**
  * **BPM Beat-Grid:** Pure-Swift Accelerate/vDSP onset-strength tempo estimator + manual **Tap Tempo** button + phase offset nudge, rendering subtle vertical beat ticks over the spectrogram/waveform (with optional snap-to-beat).
  * **Vocal Pitch (F0) Contour:** Lightweight Accelerate/vDSP autocorrelation / YIN fundamental-frequency trace drawn as a faint translucent curve over the dry vocal spectrogram so melisma and held-note cutoffs are immediately visible.

---

## 6. Zero-Code Audio-Reactive FX Modulation (`19k`)

* **Envelope Extraction (`KaraokeAudioEnvelopeEngine.swift`):**
  * Pure-Swift Accelerate/vDSP RMS loudness (`0.0...1.0` normalized per song) and onset/beat-peak detector running on the active vocal stem (or raw mix if no stem is cached), cached under disposable `Cache/<id>/karaoke_envelopes/` (`isExcludedFromBackup = true`).
* **Modulation Targets (`AudioReactiveConfig`):**
  * Optional per-slot modulation sliders (`amount: 0.0...1.0`, `threshold`, `smoothingMs`) scaling:
    1. **Glow / Blur Intensity** (`\blur` & halo alpha)
    2. **Scale-Pop Amplitude** (`\fscx`/`\fscy` beat peak)
    3. **Backdrop Ripple / Equalizer Height** (Slot 5)
    4. **Particle Burst / Density Multiplier** (Slot 4, still strictly respecting the `<= 600` events/line cap)
* **Deterministic ASS Export:** Bakes the sampled per-syllable loudness/beat values directly into standard `\t` / `\fscx` / `\blur` / particle count outputs so exported `.ass` files play identically in every `libass`/mpv player with zero runtime audio dependency.

---

## 7. Global Guardrails (`19j` & `19k`)

* Hard cap of `<= 600` emitted events/line across all 5 slots + multi-vocalist + audio-reactive modulation combined.
* `ASSExporter` remains **byte-identical** to all golden fixtures when no karaoke styles/animations/blocks are present.
* All batch/recording/drag/import actions commit in one single atomic `⌘Z` undo step and respect `CueLockFlags`.
* Zero new SwiftPM packages; all temporary caches live under `Cache/` (`isExcludedFromBackup = true`), never `Projects/`.