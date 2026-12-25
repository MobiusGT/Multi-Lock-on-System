# Multi Lock-on System — Design System

Native macOS 27 Liquid Glass throughout (Apple Silicon `arm64`, macOS 27.0+). Views use tokens from `Sources/MultiLockOnSystem/UI/` and never raw colors, radii, spacing numbers, or durations.

## Accent & Theme (`UI/Theme.swift`)
- `ThemeStore.defaultID` stays `"system"`, following the accent chosen in macOS System Settings. Users can pick an app accent in `Settings > Appearance`.
- Read accents through `.tint`, `Palette.accent` (fills/selection), `Palette.accentText` (deep shade in light mode, light shade in dark mode), and `Palette.onAccent` (text/symbols on an accent fill, never fixed white).
- Never hard-code an accent hex outside `Theme.swift`.

## Spacing & Grid (`UI/Grid.swift`)
- Every padding, gap, and metric sits on the 4 pt grid via `Space`: `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `section 32`, `margin 20`.
- Window and page margins use `Space.margin` (20 pt); cards pad `Space.lg` (16 pt); related controls sit `Space.sm` (8 pt) apart; groups sit `Space.xl`–`Space.xxl` apart.
- Mark custom pages, banners, and cards with `.gridArea` and `.gridProbe` so `tools/check-layout.swift` verifies alignment on every snapshot.

## Surfaces & Status (`UI/Surfaces.swift`)
- Keep system backgrounds (`.background`, `.windowBackground`) and semantic text (`.primary`, `.secondary`) for standard chrome. `.tertiary` is for symbols and separators only. Text that matters least uses `Surface.quietText`, which stays readable in Dark Mode.
- Dark Mode is a ladder, and higher is lighter: `Surface.canvas` `#0F0F0F` behind pages, forms and scroll views, `Surface.logBackground` `#111113` for recessed text wells, `Surface.card` `#17171A` for cards, rows and panels, `Surface.control` `#1D1D21` for tags that are off, `Surface.sheet` `#1D1D21` behind sheets, `Surface.cardHover` `#212126` for hover. Edges are `Surface.hairline`, 10% white. A selected row has `Palette.accentSoft` and an accent outline.
- Give every page and form `.workspaceCanvas()` and the content of every `.sheet` `.sheetCanvas()`. Both do nothing in Light Mode, which keeps the backgrounds of the system. Never put them behind the sidebar, the toolbar or glass.
- Custom surfaces (`Surface.card`, `Surface.cardHover`, `Surface.hairline`, `Surface.logBackground`) stay subtly translucent in neutral states and specify all four appearances: light, dark, high-contrast light, high-contrast dark.
- Semantic status colors (`Surface.success`, `Surface.warning`, `Surface.danger`, `Surface.info`) always pair with an SF Symbol and text label—never color alone. `Surface.sign` (magenta) marks cues tagged as signs, so they never read as the blue `Top` badge or the indigo `OP`: keep at least 35° of hue between Sign and OP. `Surface.opening` (indigo), `Surface.ending` (pink) and `Surface.karaoke` (teal) mark songs, through `StatusTone` or `SongSection.tone`.

## Radii (`UI/Radius.swift`)
- `xs 6` chips/key caps, `sm 8` controls/badges, `row 10` row hover fills, `md 12` cards/banners, `lg 18` preview wells, `xl 26` floating glass.
- Keep inner corners concentric: `inner = max(outer - padding, Radius.xs)`.

## Layout (`UI/Layout.swift`)
- Standardize shell widths (`sidebarMin 200`, `sidebarIdeal 220`, `sidebarMax 240`, `inspectorMin 240`, `inspectorIdeal 280`, `inspectorMax 340`, `settingsWidth 520`, `windowMinWidth 880`, `windowMinHeight 560`).
- Pages must fit the `880 pt` minimum window, which leaves about `640 pt` beside the sidebar. Below `compactPageWidth 880`, wrap dense control rows with `AdaptiveRow(wraps:)` instead of letting them widen the page.
- Sheets use `sheetCompact 360`, `sheetRegular 480`, or `sheetWide 640`. Never hard-code control heights; use `.controlSize`.

## Motion (`UI/Motion.swift`)
- Every animation goes through `Motion` (`hover`, `quick`, `ui`, `select`, `appear`, `dismiss`, `listChange`) and automatically disables or cross-fades under `accessibilityReduceMotion`.
- Search results, toolbar preset switching, and fast cue switching never animate. Numbers roll with `.contentTransition(.numericText())`; units stay static.

## Shared Controls & Global UI/UX Rules (`UI/Components.swift`, `UI/WindowBehavior.swift`)
- **Full-Row Clickable Disclosures (`FullRowDisclosure`):** Never use raw `DisclosureGroup` rows where only the chevron clicks. Use `FullRowDisclosure` (full-width `.plain` `Button` + `.contentShape(Rectangle())`) so clicking anywhere across the row toggles expansion.
- **No Single-Option Dropdowns (`AdaptiveOptionPicker`):** Whenever a picker has `<= 1` option, `AdaptiveOptionPicker` renders a clean static read-only value label instead of a 1-item popup menu.
- **Hover Tooltips Everywhere:** Every button, toggle, picker, slider, stepper, text field, and parameter carries a concrete `.help(...)` tooltip.
- **Contextual Info Popovers (`InfoPopoverButton`):** Place `InfoPopoverButton` (`info.circle`) next to non-obvious settings (API key instructions, RAM budgets & Experimental Mode, custom model entry, media resolution, worker extras, exclusion masks, style samples).
- Put `.noInitialFocus()` on windows, sheets, and Settings `TabView`, and `.fitsContent()` on Settings `Form` tabs and sheets. Liquid Glass belongs on navigation and floating controls only. One primary (`.borderedProminent`) button per page or card.
