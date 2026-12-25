# Anime-Genre Karaoke Pack & Image-to-ASS Importer Reference (Milestone 19l)

Distilled specification for MLS's **Milestone `19l`**:
1. Pure-Swift **Image (PNG/WebP/JPEG) → Multi-Color ASS `\p1` Importer** (zero external dependencies) so users can drop their own custom icons/emblems/sprites into Bouncing Guides, Slot 4 Particles, Slot 5 Backdrops, and `.gatx` packs.
2. **Anime-Genre Karaoke Pack**: ~20 original, legally safe CC0 multi-color `CompositeVectorIcon` assets, multi-layer bouncing guides with impact squash/spin/flash, and **75+ one-click anime-archetype presets** across 10 genres (pushing MLS past **200+ built-in presets**).
3. **Strict mpv / IINA `libass` Compatibility Gate** guaranteeing every muxed `.mkv` karaoke track plays identically in mpv and IINA at 60–120 fps.

---

## 1. Strict mpv / IINA `libass` Compatibility Rules (Enforced in Code & Tests)

Because both **mpv** and **IINA** render muxed `.ass` tracks through `libass` (and MLS never re-encodes video):

1. **No Animated Vector `\clip(m ...)` Inside `\t(...)`:**
   - `libass` smoothly interpolates rectangular `\clip(x1,y1,x2,y2)` inside `\t(...)`, but **does not interpolate vector `\clip(m ...)` inside `\t(...)`**.
   - All diagonal slashes, iris reveals, and angled brush wipes MUST use animated `\p1` vector overlays, stepped rectangular `\clip` bands, or short discrete frame slices.
2. **Explicit Scaling & Alignment Headers:**
   - Emit explicit `PlayResX`, `PlayResY`, `LayoutResX`, `LayoutResY`, and `ScaledBorderAndShadow: yes` on every exported script.
   - Emit explicit `\an` (typically `\an5` for centered icons/backdrops) and `\pos` / `\move` on every `\p1` event so coordinates never drift across 720p, 1080p, 4K, or Retina displays.
3. **Blur & Event-Count Guardrails:**
   - Clamp `\blur` radii (`<= 8.0–10.0`) to protect `libass`'s glyph/bitmap cache.
   - Enforce the global hard ceiling of **`<= 600` emitted events/line** across all 5 slots + choreography + composite icons combined.
4. **Automated `libass` Render Gate:**
   - Every anime-genre preset and every built-in `CompositeVectorIcon` must pass PsychoFrame's headless `inspectASS` + `rasterizeASSBitmaps` test gate (zero parse errors, non-empty rendered bounds, valid event counts).

---

## 2. Pure-Swift Image (PNG / WebP / JPEG) → `\p1` Importer (`ImageToASSVectorConverter.swift`)

Uses macOS `ImageIO` and `CoreGraphics` inside `MultiLockOnSystemKit` (zero external SwiftPM packages) to convert user-supplied raster images into layered `CompositeVectorIcon` assets compatible with `libass` / mpv / IINA:

### Two Conversion Modes
1. **Smooth Vector Trace (Logos, Emblems, Cel-Shaded Art, Stickers):**
   - Decode via `CGImageSource`, trim transparent margins, and downscale to a clean working canvas (`64...128 px` longest edge).
   - Optional **Background Removal Threshold** (`0.0...0.4`, flood-fill from image corners against corner background color) for opaque JPEGs/PNGs without an alpha channel.
   - Quantize opaque pixels to **`2...12` colors** (deterministic median-cut / k-means).
   - Extract per-color binary masks, trace contours via **marching squares**, simplify polygons via **Ramer–Douglas–Peucker** (`epsilon` driven by Detail/Smoothing slider), and emit stacked `\p1` layers centered in a `20×20` nominal box around `(0, 0)` (bottom-to-top painter's order, largest area first).
2. **Crisp Pixel-Sprite Mode (8-bit / 16-bit Pixel Art):**
   - Auto-suggested when source dimensions `<= 48×48` (or manually toggled).
   - Merges adjacent horizontal runs of identical palette pixels per row into exact integer `\p1` rectangles (`m x y l x2 y l x2 y2 l x y2`), keeping `.ass` output compact and pixel-sharp.

### Safety Caps & Preview UI
* **Hard Safety Caps:** Max **`12` color layers** and max **`400` total vertices** per imported icon (auto-increases simplification `epsilon` if exceeded, or shows a clear warning).
* **Complexity Badge:** Auto-classifies imported icons as **Light** (`<= 120` vertices), **Medium** (`121–260`), or **Heavy** (`261–400`).
* **Import Custom Icon Sheet:**
  * Drag-and-drop or `NSOpenPanel` (PNG, WebP, JPEG, SVG).
  * Side-by-side **Original Image** vs. **Live `libass`-Rendered Preview** (rendered via PsychoFrame `rasterizeASSBitmaps`).
  * Live sliders: **Mode** (Smooth Trace / Pixel Sprite), **Colors (`2...12`)**, **Detail / Smoothing**, and **Remove Background**.
  * Clear note in UI: flat icons, anime emblems, cel-shaded art, and pixel sprites convert cleanly; complex photos posterize to 2–12 flat color bands.
* **Storage & Portability:** Saved locally in the user's Custom Icon Library (`Application Support/.../CustomIcons/`), immediately selectable in **Bouncing Guides**, **Slot 4 Particles**, and **Slot 5 Backdrops**, and bundled cleanly inside **`.gatx`** exports.

---

## 3. Multi-Layer Bouncing Guide Upgrade (`CompositeBouncingGuide`)

Upgrades `19h`'s single-dot `bouncingBallGuide` to support any built-in or user-imported `CompositeVectorIcon` (2–4+ stacked `\p1` layers):

* **Motion & Physics:** Parabolic 2-segment `\move` arc hopping from syllable `i` center `(sx_i, sy_i - offset)` to syllable `i+1` center `(sx_{i+1}, sy_{i+1} - offset)` synced to `kdur`.
* **Beat-Impact Modifiers (Toggleable):**
  * **Impact Squash & Stretch:** Brief `\fscx122\fscy78` -> `\fscx100\fscy100` on landing.
  * **Roll / Spin:** Continuous `\frz` rotation across each hop.
  * **Impact Flash / Catch Wobble:** Brief white glow pulse or left-right `\frz±18°` wobble + 3 tiny confirmation stars on the final syllable of the line.

---

## 4. ~20 Original CC0 Multi-Color `CompositeVectorIcon` Assets

All legally safe, original CC0 multi-layer `\p1` definitions centered in a `20×20` unit box (2–4 layers each):

1. **Capture Capsule Orb** *(Monster Tamer)*: Top red hemisphere (`&H2626E8&`), bottom white hemisphere (`&HFFFFFF&`), dark center band (`&H222222&`), white/glow center button.
2. **Amber 4-Star Orb** *(Adventure)*: Warm orange sphere (`&H1888FF&`), soft inner highlight, 4 tiny crimson 5-pt stars inside.
3. **Target Lock-On Reticle** *(Mecha / MLS Signature)*: Outer segmented cyan ring (`&HFFE040&`), 4 corner ticks, inner pulsing red dot (`&H3030FF&`).
4. **Prism Star Wand** *(Magical Girl)*: Gold handle (`&H40D4FF&`), pink winged collar (`&HAA66FF&`), bright yellow star tip with white core.
5. **Arcane Magic Circle** *(Isekai RPG)*: Concentric outer & inner geometric rings + 6-point inscribed star (`&HFFE880&` + `\blur1.5`).
6. **Cat Paw Stamp** *(Slice-of-Life)*: Soft pink main pad + 4 toe beans (`&HBBBBFF&`) with warm cream outline.
7. **Concert Penlight** *(Idol Live)*: White handle + glowing neon tube (`&HFF66FF&` / customizable vocalist color + `\blur2`).
8. **Spirit Wisp (`Hitodama`)** *(Supernatural)*: Pale cyan outer flame teardrop + bright white inner core (`\blur2`).
9. **Paper Talisman (`Ofuda`)** *(Dark Fantasy)*: Cream vertical rectangle with crimson border & minimal geometric brush strokes.
10. **Paper Plane** *(School / Romance)*: Crisp white folded wing + light-blue underside shadow fold.
11. **Floating Mana Crystal** *(Fantasy RPG)*: Multi-faceted diamond with bright cyan left facet and deep sapphire right facet.
12. **Thunder Bolt Emblem** *(Action)*: Vivid yellow lightning bolt with crisp dark outline and white inner highlight.
13. **3-Petal Spinning Seal** *(Battle Shonen)*: Crimson outer ring + 3 symmetric curved teardrops around center.
14. **Guild Crest Shield** *(Isekai)*: Metallic silver shield frame + royal blue center emblem + gold star.
15. **Summer Firework Burst** *(Festival)*: Multi-ray radial `\p1` burst with dual-color outer/inner tips.
16. **Crown Jewel** *(Idol / Royal)*: 3-point gold crown with crimson & sapphire gem dots.
17. **Katana Cross-Slash** *(Samurai)*: Crisp white diagonal blade streak + cyan/crimson outer aura.
18. **Mecha Wing Emblem** *(Mecha)*: Swept angular twin-wing chevron in white & cobalt blue.
19. **Pixel Heart** *(Retro 8-bit)*: Crisp integer-grid stepped pixel heart (red fill + white specular pixel + black outline).
20. **Sakura Blossom** *(Romance)*: 5-petal pink blossom with golden-yellow center stamen.

---

## 5. 75+ Legally Safe Anime-Genre Presets (10 New Genre Categories)

Expand `KaraokeAnimationPreset.curated` past **200+ total built-in presets** by adding 10 dedicated Anime-Genre categories (~7–8 curated presets each, all verified by `libass` and using lazy `Cache/karaoke_previews/` thumbnails):

1. **Mecha & Sci-Fi (8):** Multi-Lock-On Reticle, HUD Boot-Up Brackets, Beam Saber Slash, Crystalline Frame Resonance, Cockpit Telemetry Scanline, Hologram Glitch Echo, Hazard Warning Lock, Orbital Thruster Trail.
2. **Battle Shonen & Martial Arts (8):** Water Breathing Wave, Flame Breathing Surge, Thunder Breathing Strike, Wind Gale Slash, Spirit Ki Aura, Impact Frame Flash, Cursed Ink Bleed, Spinning 3-Petal Seal.
3. **Monster Tamer & Adventure (7):** Capture Capsule Bounce, Capture Catch-Wobble Finale, 4-Star Amber Orb Guide, Elemental Type-Shift Gradient, Thunder Spark Arc, Guild Badge Stamp, Adventure Horizon Sweep.
4. **Magical Girl (8):** Prism Star Wand Guide, Transformation Ribbon Wrap, Crescent Moon Halo Ripple, Crystal Heart Bloom, Pastel Rainbow Wave, Diamond Stardust Burst, Starlight Curtain Reveal, Ribbon Pop & Hollow.
5. **Isekai & Fantasy RPG (8):** Rotating Arcane Magic Circle, RPG Status Window Frame, Summoning Light Pillar, Floating Mana Crystal, Level-Up Golden Flare, Guild Crest Pop, Enchanted Rune Glow, Portal Iris Reveal.
6. **Idol & Stage Live (7):** Concert Penlight Wave, Crossing Stage Spotlights, Live Equalizer Bounce, Confetti & Heart Cannon, Encore Spotlight Handoff, Prism Stage Gradient, Star Crown Pop.
7. **Slice-of-Life & Romance (8):** Cat Paw Stamp Bounce, Sakura Petal Drift, Chalkboard Sketch Reveal, Window Raindrop Ripple, Paper Plane Entry, Summer Festival Fireworks, Cozy Cafe Halation, Blush Glow Fade.
8. **Dark Fantasy & Supernatural (7):** Floating Talisman Drift, Spirit Wisp Orbit, Blood-Moon Eclipse, Shattered Mirror Pop-Off, Falling Crow Feathers, Crimson Thread Sweep, Cursed Seal Burn.
9. **Historical / Samurai & Manga (7):** Calligraphy Brush Unfurl, Sumi-e Ink Splatter, Manga Speedline Impact, Halftone Comic Flash, Gold-Leaf Kintsugi Glow, Katana Diagonal Slash, Woodblock Stamp Pop.
10. **Retro 80s/90s OVA & City-Pop (7):** Classic Broadcast Yellow Halation, City-Pop Chrome Sunset, VHS Tracking Tear, RGB Chromatic Split, Arcade 8-Bit Pixel Heart, Synthwave Horizon Grid, Laserdisc Neon Glow.

---

## 6. Guardrails & Integration

* **Zero External Dependencies:** Image decoding/quantization/marching-squares/RDP live purely in `MultiLockOnSystemKit` (`ImageIO` + `CoreGraphics`).
* **Golden Parity:** `ASSExporter` remains byte-identical to all golden fixtures when no karaoke styles/animations/blocks are present.
* **No `CFBundleDocumentTypes`:** Keep `Info.plist.in` untouched; expose custom image import via `NSOpenPanel` and drag-and-drop inside the Karaoke Library.