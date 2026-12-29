# Multi Lock-on System — DesignKit Spec

Custom SwiftUI parts under `Sources/MultiLockOnSystem/DesignKit/` are **strictly limited to the 5 specialized controls macOS 27 lacks natively**. Every sidebar, toolbar, menu, list, form, picker, and Settings tab stays 100% native AppKit/SwiftUI using `design/DESIGN-SYSTEM.md`.

## Feel
**Calm, precise, studio-grade.** Visual weight belongs to the video frame, cropped subtitle image, and text under review—never decorative chrome.

## Window activity

`ActivityBar` uses native controls in a 32 pt row (`LayoutMetric.activityBarHeight`) below the workspace and Theater QC. Its height stays fixed for **Ready**, a running job, a wait and a failure. Keep the song and noise notices inside the workspace above the row. At 880×560 the compact Karaoke preview and a full row of choices must remain visible.

The oldest running job comes first, followed by waiting jobs and unresolved failures. The count opens a list with per-job navigation and **Stop**. The failure message opens through **Details** and stays until **Dismiss**. Capture & Queue owns **Pause** and **Resume**. Modal sheets retain their progress indicators.

Only the bar reads the queue snapshot. `ActivityCenter` publishes at most once per 100 ms and has no idle timer. Keep progress, ETA and per-line counters out of page bodies. An estimate starts with completed work and excludes warmup and waits.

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
- **Pointer:** One drag gesture in the fixed `captureZoneCanvas` space serves every region. `CaptureZoneHitTester` checks the selected region's handle pads first, then the smallest box under the pointer, so no zone can cover another. Live geometry stays in the view and commits once on release.
- **Accessibility:** Full keyboard nudging (4 px / 16 px with Shift), VoiceOver announces normalized bounds and pixel crop rect, Differentiate Without Color uses distinct dash patterns (solid = Bottom, dashed = Top, diagonal hatch = Exclusion Mask).

### 2. `OCRDiffStrip`
Inline token-level diff bar in **Flagged Review** comparing Engine A baseline text against Engine B OCR text.
- **Anatomy:** Leading source labels (`Engine A` / `Engine B` + `sparkles` AI badge), wrapping horizontal flow of unchanged, removed (`KitInk.diffRemoved` + strikethrough), and added (`KitInk.diffAdded` + underline under Differentiate Without Color) tokens, and one-click `Use Engine A` / `Use Engine B` buttons.
- **States:** `identical` (collapsed subtle "Engines match" pill), `mismatch` (token diff spans highlighted), `hover` (action buttons reveal hover fill), `disabled` (dimmed during active run).
- **Accessibility:** VoiceOver reads a single summary ("Engine A says …, Engine B says …") instead of fragmented token spans.

### 3. `STTCompareCard`
4-layer synchronized inspection and inline editing card in **Sub Review**.
- **Anatomy:**
  1. **Header & Media Strip:** Cue index + monospaced `HH:MM:SS.mmm → HH:MM:SS.mmm` with `-50ms` / `+50ms` nudge buttons, live CPS badge (`.monospacedDigit()`), cropped RGB cue frame preview, and `⌥Space` play/pause clip audio button with playhead progress bar.
  2. **Editable OCR Layer:** Always-editable multi-line text field (`⌘Return` Verify & advance, `⌘I` Italic, `⇧⌘T` Top Zone, `⇧⌘D` Dual Speaker).
  3. **Toggleable STT Layers (0–3 sub-rows):** Original Transcript, Romanization, and English STT Translation (`sparkles` marked when model-generated) with `Copy to Editor` and `Insert Below` buttons.
- **States:** `rest`, `selected` (accent border following `@Environment(\.appearsActive)`), `verified` (subtle green check badge), `flagged` (reason badges), `playingAudio` (active playhead scrub bar), `disabled`.
- **Optional parts:** a `RowHandle` that lifts the whole card or row (the others slide aside and leave a slot; several selected ones travel as a deck), the magenta `SignBadge` with **Mark as Sign** and its comment field, the `SongBadge` with **OP** (indigo), **ED** (pink) and **Karaoke** (teal), red dots under misspelled words and an amber line under punctuation errors (`SpelledTextField`, right-click to correct), and a `HygieneCallout` with **Fix** and **×** below the text.
- **Marks (18p):** `LineMark` has the symbol, help and color of Top, Sign, OP, ED, Karaoke, the locks and Verified. **Detailed** writes them out in a `StatusBadge`. **Compact**, **Gallery**, **Classic** and **Frame & Subtitle** show a `LineMarkPill` (20 × 16 pt, filled, no outline, only says something) or a `LineMarkToggle` (28 pt wide, outlined, takes its color while it is on). Both have fixed widths and native help, and nothing expands under the pointer. OP and ED stay two letters.
- **Long lists:** `ReusedRowList` shows any number of lines with a few rows. What a row draws is a plain value (`CompareLine`), so nothing is looked up while the list scrolls. A new part of the card belongs in a `RowPart` with the step in which it goes on to the next line. A part that some lines do not have is a `KeptPart` inside a `KeptStack` or `WrappingRow`. Each step has a signal of its own (`RowSteps`), and a row keeps its size until it is ready, because another size makes SwiftUI lay out all of it. A layout in a row is a `PlainLayout`. No shadows, blur, glass or `GeometryReader` in a row. A page where someone types takes its lines from `EpisodeLines`, not from `@Query`, which reads every line again for each letter. `APP_SNAPSHOT_PAGES=stt-scroll tools/snap.sh` measures the frames.
- **Classic rows:** `ClassicRow` shows a line in 28 pt: handle, number, start, end, marks and the text with its squiggles. It has no buttons or text box, so a `RowGrip` behind it takes the pointer everywhere, and each symbol has one of its own, because no `.help` shows through a grip on top: a click selects, a drag moves, and a click on the text, a double-click elsewhere or `Return` puts a `ClassicInlineField` in place of the text. `RowGrip.TextColumn` takes that click and shows a text that is cut off under the pointer. Only the row that is edited has a text box.
- **Panes:** `SplitDivider` is the gap between two panes. It reports how far it was dragged, and a solver in the Kit such as `ClassicWorkspaceLayoutSolver` decides where the panes go. A double-click puts them back. The video pane of Classic takes the shape of its video, so neither divider leaves bars beside or above the picture.
- **Times and frames:** every place in Sub Review that shows a time takes `Time | Frames` from the model. `FrameRangeEditor` edits both ends (regular, compact and tight), `SetFrameEdgeButtons` sits below a video, and only the leaf `FrameReadout` follows the playback clock. A row gets its range as finished text. `rowFilling()` marks the one part of a `WrappingRow` that takes the room left in its row, so a longer number never makes the row taller.
- **Full frame:** `CueFrameSheet` shows the same line with its frame. `FrameStageLayout` puts the editor below or beside the frame, so nothing scrolls and no bars appear. `closesOnClickAway` closes it with a click on the window behind it, which runs the same code as **Done**. That click does nothing else, except on the title bar.
- **Video of a line:** `LineVideoView` shows live video only, dark until it waits at the start of the line. `VideoZoomSurface` puts the video and `LineSubtitles` into one transform, so the text stays on the picture at `1.0×–8.0×`. Pinch, scroll and drag have no visible controls, and `VideoZoomReset` shows only while there is something to reset. With a `bandTrack`, `LineBandLayout` puts the picture between two `LineBand`s in the same room, and `LineSubtitles` is away.
- **One player, one picture:** a sheet over the page takes the player with a `LineVideoOwner` of its own. Until it closes, the `LineVideoView` below stays dark and its `LineSubtitles` leaves the script alone, because two viewports would take the picture from each other without end. `KaraokeAnimationSheet` shows a draft of `KaraokeAnimationShelf` on that video, which redraws after each change and never starts by itself. Without a video, `KaraokeBackdropStage` loops pictures of libass on a dark backdrop instead.
- **Text boxes:** pass the help of a `SubtitleTextField` or `SpelledTextField` as `help:`, never as `.help`. The box shows its whole text there while some of it is cut off.

### 4. `PsychoFramePlayerView`
Embedded `PsychoFrame` video preview and transport chrome in **Sub Compare** (`⌘6`), Timing Fixer, AI Drafts, Karaoke, the Blu-ray playlist picker and the Pop-Out Monitor.
- **Anatomy:** Chromeless Metal `PsychoFrameViewport` with a leaf-isolated timecode and scrubber, plus MLS-owned Liquid Glass pills: transport (keyframe and frame steps, Play/Pause, `A-B` loop ±250 ms, `0.5×`–`2.0×` speed, volume), HDR output, and QC (audio track, Title-Safe Guide, Collision Boxes, Onion-Skin, Eyedropper, Deinterlace, YCbCr Matrix, `Set Start`/`Set End` from playhead).
- **Sizes:** Full width puts a `224 pt` video above the controls. `isCompact` puts a 16:9 video (`96–224 pt` tall) beside them. Sub Compare uses it when the window cannot show the full player, waveform and timeline while keeping `200 pt` for its rows. On narrow pages the video shrinks so the controls keep `420 pt`, and the control rows wrap. The Karaoke page puts the video into a `PlayerStageLayout`: the video has the shape of its picture, the tools of the page get the rest of the row, and the controls are below both.
- **States:** `ready` (live playback with the Master `.ass` overlay), `loading`, `noVideo` (inline `Attach Video…` stage), and `preview` (gallery and snapshots, no engine or media). A status note reports playback problems inline.

### 5. `AudioWaveformStripView`
Compact (~64 pt) interactive mini audio waveform timing strip below `PsychoFramePlayerView` in **Sub Compare** (`⌘6`).
- **Anatomy:** SwiftUI `Canvas` rendering an 8–10 s centered amplitude envelope (`AudioWaveformExtractor` zero-subprocess cached WAV reader or 8 kHz FFmpeg pipe slice with 24-window LRU cache), dimmed neighbor cue spans, translucent active cue selection (`Palette.accentSoft`) with draggable Start/End rail handles & grip tabs, one-point FFmpeg shot-cut lines (`KitInk.exclusionMask`), and live `PsychoFrame` playhead hairline (`Surface.warning`).
- **Interactions & States:** Click background to seek the embedded player; drag Start/End handles with live `KitInk.scrim` timestamp pill and `±120 ms` magnetic shot-cut snapping (hold `Option` to bypass), committing an atomic `⌘Z`-undoable manual timing override on release while clamping against immediate neighbors (`min 150 ms`); `loading`, `empty`, `dragging`, and `disabled` states.
- **Spectrogram:** `CueSpectrogramPanel` sits 4 pt below the strip in Sub Review while **View ▸ Show Spectrogram** is on. It shows the same seconds from 0 to 8 kHz as cached 4 s pictures, so a scroll or the playhead never computes anything. Dark in both appearances, because brightness is the loudness. The scene-cut lines (`SceneCutTicks`) are one sharp point wide and go through both views.
- **Syllables (19d-3b):** `SyllableOverlay` lies on the strip and the spectrogram of a karaoke line: 1 pt dividers in `Surface.karaoke`, 3 pt in the accent color under the pointer, and a band with one button for each syllable. A syllable without room for its text keeps its button and tooltip. Only `SyllableRails` and the band read `SyllableDrag`, so a drag redraws nothing else, and the line changes once when it ends. The first and last divider leave the Start and End handles of the line on top.
- **Gallery:** `DesignKit/KitGallery.swift` renders all 5 parts across all states in light and dark mode when launched with `APP_KIT_GALLERY=1`.
