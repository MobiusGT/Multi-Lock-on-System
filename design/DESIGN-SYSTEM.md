# Multi Lock-on System — Design System

Native macOS 26 Liquid Glass throughout. Views use tokens from `Sources/MultiLockOnSystem/UI/` and never raw colors, radii, spacing numbers, or durations.

## Accent & Theme (`UI/Theme.swift`)
- `ThemeStore.defaultID` stays `"system"`, following the accent chosen in macOS System Settings. Users can pick an app accent in `Settings > Appearance`.
- Read accents through `.tint`, `Palette.accent` (fills/selection), `Palette.accentText` (deep shade in light mode, light shade in dark mode), and `Palette.onAccent` (text/symbols on an accent fill, never fixed white).
- Never hard-code an accent hex outside `Theme.swift`.

## Spacing & Grid (`UI/Grid.swift`)
- Every padding, gap, and metric sits on the 4 pt grid via `Space`: `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `section 32`, `margin 20`.
- Window and page margins use `Space.margin` (20 pt); cards pad `Space.lg` (16 pt); related controls sit `Space.sm` (8 pt) apart; groups sit `Space.xl`–`Space.xxl` apart.
- Mark custom pages, banners, and cards with `.gridArea` and `.gridProbe` so `tools/check-layout.swift` verifies alignment on every snapshot.

## Surfaces & Status (`UI/Surfaces.swift`)
- Keep system backgrounds (`.background`, `.windowBackground`) and semantic text (`.primary`, `.secondary`, `.tertiary`) for standard chrome.
- Custom surfaces (`Surface.card`, `Surface.cardHover`, `Surface.hairline`, `Surface.bannerFill`) stay subtly translucent in neutral states and specify all four appearances: light, dark, high-contrast light, high-contrast dark.
- Semantic status colors (`Surface.success`, `Surface.warning`, `Surface.danger`, `Surface.info`) always pair with an SF Symbol and text label—never color alone.

## Radii (`UI/Radius.swift`)
- `xs 6` chips/key caps, `sm 8` controls/badges, `row 10` row hover fills, `md 12` cards/banners, `lg 18` preview wells, `xl 26` floating glass.
- Keep inner corners concentric: `inner = max(outer - padding, Radius.xs)`.

## Layout (`UI/Layout.swift`)
- Standardize shell widths (`sidebarMin 200`, `sidebarIdeal 220`, `sidebarMax 240`, `inspectorMin 240`, `inspectorIdeal 280`, `inspectorMax 340`, `settingsWidth 520`, `windowMinWidth 880`, `windowMinHeight 560`).
- Sheets use `sheetCompact 360`, `sheetRegular 480`, or `sheetWide 640`. Never hard-code control heights; use `.controlSize`.

## Motion (`UI/Motion.swift`)
- Every animation goes through `Motion` (`hover`, `quick`, `ui`, `select`, `appear`, `dismiss`, `glide`, `listChange`) and automatically disables or cross-fades under `accessibilityReduceMotion`.
- Search results, toolbar preset switching, and fast cue switching never animate. Numbers roll with `.contentTransition(.numericText())`; units stay static.

## Shared Components & Window Behavior (`UI/Components.swift`, `UI/WindowBehavior.swift`)
- Use `StatusBadge`, `InlineBanner`, and `SectionCard` for consistent readiness banners, dependency/engine state pills, and grouped cards.
- Put `.noInitialFocus()` on windows and Settings `TabView`, and `.fitsContent()` on Settings `Form` tabs so windows open calm with zero spurious focus rings or unused scroll bars.
- Liquid Glass belongs on navigation and floating controls only—never on content cards or rows.
- One primary (`.borderedProminent`) button per page or card.
