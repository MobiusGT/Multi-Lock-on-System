# Multi Lock-on System — DesignKit Spec

Custom SwiftUI parts under `Sources/MultiLockOnSystem/DesignKit/` are **strictly limited to the 5 specialized controls macOS 26 lacks natively**. Every sidebar, toolbar, menu, list, form, picker, and Settings tab stays 100% native AppKit/SwiftUI using `design/DESIGN-SYSTEM.md`.

## Feel
**Calm, precise, studio-grade.** Visual weight belongs to the video frame, cropped subtitle image, and text under review—never decorative chrome.

## Tokens
All 5 DesignKit parts read `Space`, `Radius`, `Surface`, `Palette`, and `Motion` from `Sources/MultiLockOnSystem/UI/` plus the specialized overlay inks below (every color defines light, dark, high-contrast light, and high-contrast dark values):

| Token | Meaning | Light / Dark | High Contrast |
| --- | --- | --- | --- |
| `KitInk.bottomZone` | Bottom include Zone border & label | `#16A34A` / `#4ADE80` | `#15803D` / `#86EFAC` |
| `KitInk.topZone` | Top (`\an8`) include Zone border & label | `#0284C7` / `#38BDF8` | `#0369A1` / `#7DD3FC` |
| `KitInk.exclusionMask` | Red hatched Exclusion Mask border & hatch | `#DC2626` / `#F87171` | `#B91C1C` / `#FCA5A5` |
| `KitInk.diffRemoved` | Engine A token replaced by Engine B | `#DC2626` @ 16% / `#F87171` @ 22% | `#B91C1C` @ 28% / `#FCA5A5` @ 34% |
| `KitInk.diffAdded` | Engine B token replacing Engine A | `#16A34A` @ 16% / `#4ADE80` @ 22% | `#15803D` @ 28% / `#86EFAC` @ 34% |
| `KitInk.scrim` | Legible dark pill behind text over video | `#0B0D12` @ 78% | `#000000` @ 92% |

## Type & Icons
- System typography only: 13 pt body, 11 pt captions/timecodes (`.monospacedDigit()`), never below 10 pt.
- Standard SF Symbols (`crop`, `nosign`, `waveform`, `play.fill`, `pause.fill`, `checkmark.circle.fill`, `sparkles`).

## Parts (Strictly 5)

### 1. `VideoCropOverlay`
Interactive normalized (`0...1`) overlay drawn over the video frame canvas in **Capture & Queue**.
- **Anatomy:** Bottom include Zone (`KitInk.bottomZone`), optional Top `\an8` include Zone (`KitInk.topZone`), 0–N red diagonally hatched Exclusion Masks (`KitInk.exclusionMask`), 8 pt corner/edge resize handles, dark scrim label pill (`Bottom`, `Top (\an8)`, `Mask 1`), and optional dashed Style Sample capture highlight.
- **States:** `rest` (1.5 pt stroke, 10% fill), `hover` (2 pt stroke, handles revealed), `selected` (2 pt stroke, solid corner handles, resize cursors), `dragging` (live pixel readout badge on scrim), `focused` (keyboard focus ring + `Move Up/Down/Left/Right` and `Resize` accessibility actions), `disabled` (40% opacity, non-interactive).
- **Accessibility:** Full keyboard nudging (4 px / 16 px with Shift), VoiceOver announces normalized bounds and pixel crop rect, Differentiate Without Color uses distinct dash patterns (solid = Bottom, dashed = Top, diagonal hatch = Exclusion Mask).

### 2. `OCRDiffStrip`
Inline token-level diff bar in **Flagged Review** comparing Engine A baseline text against Engine B OCR text.
- **Anatomy:** Leading source labels (`Engine A` / `Engine B` + `sparkles` AI badge), wrapping horizontal flow of unchanged, removed (`KitInk.diffRemoved` + strikethrough), and added (`KitInk.diffAdded` + underline under Differentiate Without Color) tokens, and one-click `Use Engine A` / `Use Engine B` buttons.
- **States:** `identical` (collapsed subtle "Engines match" pill), `mismatch` (token diff spans highlighted), `hover` (action buttons reveal hover fill), `disabled` (dimmed during active run).
- **Accessibility:** VoiceOver reads a single summary ("Engine A says …, Engine B says …") instead of fragmented token spans.

### 3. `STTCompareCard`
4-layer synchronized inspection and inline editing card in **STT Compare**.
- **Anatomy:**
  1. **Header & Media Strip:** Cue index + monospaced `HH:MM:SS.mmm → HH:MM:SS.mmm` with `-50ms` / `+50ms` nudge buttons, live CPS badge (`.monospacedDigit()`), cropped RGB cue frame preview, and `⌥Space` play/pause clip audio button with playhead progress bar.
  2. **Editable OCR Layer:** Always-editable multi-line text field (`⌘Return` Verify & advance, `⌘I` Italic, `⇧⌘T` Top Zone, `⇧⌘D` Dual Speaker).
  3. **Toggleable STT Layers (0–3 sub-rows):** Original Transcript, Romanization, and English STT Translation (`sparkles` marked when model-generated) with `Copy to Editor` and `Insert Below` buttons.
- **States:** `rest`, `selected` (accent border following `@Environment(\.appearsActive)`), `verified` (subtle green check badge), `flagged` (reason badges), `playingAudio` (active playhead scrub bar), `disabled`.

### 4. `MPVPlayerView`
Embedded-only `libmpv` video preview canvas and transport strip in **Sub Compare** (`⌘6`).
- **Anatomy:** 16:9 `CAOpenGLLayer` (`vo=libmpv`, `hwdec=videotoolbox`) canvas dynamically backed by IINA's bundled `libmpv.2.dylib` or updatable Homebrew `mpv` (never spawns an external player window), paired with a native transport bar (`Play`/`Pause`, `A-B Loop` ±250 ms, `0.75×`/`1.0×`/`1.25×` speed, audio track picker, monospaced timecode, `Set Start`/`Set End` from playhead, and engine status badge).
- **States:** `ready` (IINA or Homebrew `libmpv` live playback + hot-reloaded Master `.ass` overlay), `noVideo` (inline `Attach Video…` stage), `missingLibrary` (friendly inline setup card with `Install mpv via Homebrew`, `Download IINA…`, and `Dependencies…` — never crashes or surfaces raw `dlopen` errors).

### 5. `AudioWaveformStripView`
Compact (~64 pt) interactive mini audio waveform timing strip below `MPVPlayerView` in **Sub Compare** (`⌘6`).
- **Anatomy:** SwiftUI `Canvas` rendering an 8–10 s centered amplitude envelope (`AudioWaveformExtractor` zero-subprocess cached WAV reader or 8 kHz FFmpeg pipe slice with 24-window LRU cache), dimmed neighbor cue spans, translucent active cue selection (`Palette.accentSoft`) with draggable Start/End rail handles & grip tabs, dashed FFmpeg shot-cut markers (`KitInk.exclusionMask`), and live `libmpv` playhead hairline (`Surface.warning`).
- **Interactions & States:** Click background to seek `libmpv`; drag Start/End handles with live `KitInk.scrim` timestamp pill and `±120 ms` magnetic shot-cut snapping (hold `Option` to bypass), committing an atomic `⌘Z`-undoable manual timing override on release while clamping against immediate neighbors (`min 150 ms`); `loading`, `empty`, `dragging`, and `disabled` states.
- **Gallery:** `DesignKit/KitGallery.swift` renders all 5 parts across all states in light and dark mode when launched with `APP_KIT_GALLERY=1`.
