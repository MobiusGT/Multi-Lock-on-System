# MLS v1.2.0 Reference Brief — Aegisub-Style Waveform & Interval Lane

Purpose: Distilled rendering math, caching, and timing-ergonomics rules from Aegisub's audio display (`AudioDisplay` / `AudioWaveformRenderer` / karaoke timing lane) for **Wave 12-6** (`Sub Compare` Detailed & Super Detailed waveform modes) so agents do not guess or clone external repos.

---

## 1. Two-Tone Peak + Average Rendering (Per-Pixel Column)

- For each horizontal pixel column covering PCM sample slice `[s0, s1)`:
  - **Outer bar (Peak / Maximum):** `peak = max(|sample[i]|)` normalized to `0...1`.
  - **Inner bar (Average / RMS):** `rms = sqrt(mean(sample[i]^2))` (or mean absolute `mean(|sample[i]|)`), normalized to `0...1`, rendered in a brighter/higher-contrast DesignKit token over the outer peak bar.
- **Why both matter:** Quiet anime dialogue over BGM often looks flat on a peak-only strip, whereas the brighter inner average highlights voice energy clearly against transient clicks and background hits.
- **Symmetry:** Draw mirrored symmetrically above and below the horizontal center axis (`y = mid ± barHeight`), clamping cleanly to `[0, halfHeight]` when vertical boost is active.

---

## 2. Independent Horizontal Zoom, Vertical Boost & Volume

- **Horizontal Zoom (`msPerPoint` / visible window):**
  - Support exponential zoom steps from a wide overview (~`12 s` visible) down to precision phoneme inspection (~`1.5 s` visible).
  - **Focal-point anchoring:** Wheel/pinch zoom anchors the timestamp under the pointer; button/slider zoom anchors the center of the active cue (or current playhead if playing) so the active line never jumps off-screen.
  - **Horizontal pan & auto-center:** Support trackpad horizontal scroll / pan across the episode window, plus automatic centering when stepping to a new cue (with a clean recenter action if the user panned away).
- **Vertical Signal Boost (Strictly Visual):**
  - Smooth visual amplitude multiplier (`1.0×` to `4.0×`, default `1.0×`, quick reset button).
  - Apply `min(1.0, value * boost)` strictly at render time — **never** link visual boost to audio playback gain (avoids clipping/crackling on loud sections).
- **Zero-Stall Audio Caching:**
  - Read uncompressed PCM directly via byte-offset seek from `stage15/audio.wav` whenever present (zero FFmpeg respawn on zoom/pan).
  - When falling back to `PsychoFrame` / FFmpeg slices, request a slightly padded window (e.g., `1.5×`–`2×` visible span) with a high-density bucket cache (e.g., 2–5 ms per bucket) so zooming in/out downsamples in memory smoothly without flickering or respawning on every slider tick.

---

## 3. Timing Markers, Drag Safety & Context Overlays

- **Active Cue Region:** Tinted selection fill between Start and End handles with distinct, crisp vertical Start/End boundary lines (`2 pt` width) and draggable handles.
- **Inactive Neighbor Lines:** Render adjacent previous/next cues in subtle muted shading so overlaps and tight gaps are visible immediately without switching rows.
- **Shot-Cut / Keyframe Markers:** Draw vertical dashed markers at detected scene cuts; dragging a Start or End handle snaps magnetically within `±120 ms` (hold `Option` to temporarily bypass snapping).
- **Drag-Start Sensitivity Threshold:** Require ~`4 pt` pointer movement before a click on/near a boundary commits to a drag, preventing accidental timing nudges when clicking to seek.
- **Distinct Position Lines & Hover Ruler:**
  - Draw a compact time-tick ruler along the top edge (major ticks every `1 s` or `0.5 s` depending on zoom, minor sub-ticks when zoomed in).
  - Display a subtle hover crosshair + floating `MM:SS.cc` cursor timestamp while hovering the strip.
  - Keep live audio playhead isolated in a leaf view so 60 fps playhead motion never invalidates the waveform canvas or parent `SubCompareView`.

---

## 4. Super Detailed Mode — Synchronized Japanese / Romaji Interval Lane

- **Layout:** Positioned directly underneath the waveform (`32–36 pt` height on the `4 pt` grid), sharing the exact same zoomed `[windowStartMs, windowEndMs]` coordinate transform pixel-for-pixel.
- **Visual Structure (Aegisub Karaoke-Lane Pattern):**
  - Crisp vertical divider ticks at every interval boundary spanning the lane (optionally extending subtly as faint tick marks along the bottom edge of the waveform).
  - Centered, single-line token/phrase labels (`Japanese` or `Romaji` toggle via `AdaptiveOptionPicker`) inside each interval cell.
  - **Overlap Prevention:** Measure or estimate minimum label width; when zoomed out too far for adjacent labels to fit cleanly, ellipsize or hide crowded intermediate labels automatically while keeping boundary ticks visible (never draw overlapping text).
  - **Direct Audition:** Clicking an interval seeks/auditions from that interval's `startMs` (audio-only by default, respecting Section A/V mutual exclusion).
- **Data Provenance (Zero AI):**
  1. **Word-Timed (`STTSegment.words`):** Use exact `[startMs, endMs]` word timestamps from Stage 1.5 when available; badge `Word-timed`.
  2. **Proportional Estimated Fallback:** When only cue/segment timestamps exist (Stage 1.5 segments without word timings, or paired JP CC + Stage 2.5 Romaji), split Japanese into mora/bunsetsu-friendly chunks or Romaji into whitespace-separated words weighted by character count across `[startMs, endMs]`; badge `Estimated`.
  3. **Unavailable:** Show a quiet centered empty hint (`No JP / Romaji reference loaded`) without collapsing the layout unexpectedly.

---

## 5. Explicitly Deferred (Not in Wave 12-6)

- **FFT Audio Spectrum Mode (`vDSP` Spectrogram):** Valuable for separating sibilants over heavy anime BGM, but deferred to a later wave so Wave 12-6 stays focused and fast. The `AudioWaveformDisplayMode` enum leaves room to add `.spectrum` cleanly later without breaking callers.