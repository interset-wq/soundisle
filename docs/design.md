# Soundisle design system

This document is the reference for the v1.3.0 UI refresh and the shared visual
language every later milestone extends. It records what the audit found, the
direction chosen, the tokens and primitives that now carry it, and how each
screen was verified.

## Audit findings (pre-v1.3.0)

A walk through every screen in light/dark at phone (390px), narrow desktop
(1000px) and wide desktop (1400px) found:

1. **Light theme leaked dark surfaces.** The desktop transport bar, sidebar
   fills and several cards hard-coded near-black constants, so switching to the
   porcelain light palette left dark rectangles stranded inside light pages.
2. **Too many one-off radii and fills.** Corners ranged from 4 to 18px with
   ad-hoc greys (`context.neutral(0.04)` … `0.12`) mixed with literal colors.
   Cards, rows and sheets did not read as one family.
3. **Chrome was dense and quiet.** Top bar, sidebar and player used compact
   text-only controls with little hierarchy; the desktop surface felt like three
   unrelated columns rather than one application.
4. **Pages drifted from each other.** Home, search, library and settings each
   solved headers, tabs, chips, empty states and skeletons differently. The
   mobile mini player and queue dock had their own visual grammar.
5. **Player page was oversized and fragile.** `player_page.dart` was over the
   1,500-line limit and mixed page state, controls, lyrics and sheets.
6. **Interaction feedback was inconsistent.** Hover fills existed in some
   lists, not others; press and focus states depended on default Material
   splashes; motion durations were hard-coded in widgets.

## Direction: Ink Glass

The target is a modern ink-navy "glass" music app rather than a recreation of
any existing client:

- **Dark theme** is deep ink navy (`#070A12` canvas, layered `#0E1422` /
  `#141C2E` / `#1B263C` surfaces) with a luminous periwinkle `#5E6BFF` accent
  and an aqua `#32CFC0` companion. Accent gradients drive primary play
  buttons, brand moments and active progress.
- **Light theme** is airy porcelain (`#F4F6FC` canvas, white cards, `#4F5AE8`
  accent) with the same geometry and hierarchy as dark, not a separate layout.
- **Surfaces are theme-aware.** All neutrals resolve through `context.neutral()`
  and `Theme.of(context).colorScheme`, so light and dark differ only by tokens.
- **Generous geometry.** 14/18/24px radii for controls, cards and feature
  panels, pill-shaped primary actions, and an 8/12/16/20/24px spacing rhythm.
- **Quiet chrome, expressive content.** Navigation and metadata stay muted;
  the playing row, primary transport and hero chart surface carry the accent.

## Tokens (`app/lib/ui/theme.dart`)

| Token | Values |
| --- | --- |
| `AppRadius` | `sm 10`, `md 14`, `lg 18`, `xl 24`, `sheet 28`, `pill 999` |
| `AppSpace` | `xxs 2`, `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `xxxl 32` |
| `AppMotion` | `fast 120ms`, `normal 200ms`, `slow 320ms`, `curve easeOutCubic`; `resolve(context, duration)` returns `Duration.zero` when `MediaQuery.disableAnimations` is set |
| `AppColors` | ink-navy dark palette, porcelain light palette, `accentGradient`, cover-derived accent with legibility clamping (`setAccent`) |
| Theme extensions | `context.neutral(alpha)` legible ramp, `subtleFill`, `subtleBorder`, `invertedFill`, `invertedInk`, `accentGradient` |

`AppTheme.dark()` and `AppTheme.light()` build an explicit Material 3
`ColorScheme` (no implicit seed tinting) and restyle text, app bar, cards,
navigation, slider, inputs, dialogs, sheets, snackbars, tooltips, menus,
scrollbars, popups and page transitions through the theme rather than
per-widget overrides.

## Shared primitives

- `PageHeaderBar`, `PageScaffold`, `HeadAction`, `PagePill` – consistent mobile
  and detail-page headers, action rows and tab-like pills.
- `SectionHeader`, `SectionCard`, `SourceBadge`, `EmptyState`, `LoadingList`,
  `ErrorState`, `showAppSnack` – shared section/chrome/state vocabulary.
- `SongTile`, `SongRow`, `SongTable`, `PlaylistCard`, `CollectionCard` –
  rounded hover/selected rows with 12–20px cover radii and accent playing
  states.
- `PillRow` / `PillWrap` – category and source filters with accent-tinted
  selected pills.
- `ToolPanel`, `ToolNotice` – toolbox surfaces shared by convert, repair, trim,
  extract and jobs tabs.
- Material controls (`FilledButton`, `OutlinedButton`, `TextButton`,
  `IconButton`, `TextField`, `Slider`, `Switch`, `TabBar`, `AlertDialog`,
  `showModalBottomSheet`) remain the base controls; their look comes from the
  theme.

## Shell refresh

- **Desktop sidebar** (`236px` expanded / `78px` collapsed): grouped
  "发现 / 音乐库" navigation, animated pill active states, gradient Agent card,
  theme-aware surfaces.
- **Desktop top bar** (`60px`): brand wordmark, search pill with `Ctrl F`
  keycap, theme popup and compact action buttons.
- **Desktop transport bar** (`90px`): theme-aware surface, gradient progress
  hairline, gradient circular play button, now-playing block, time/volume/queue
  controls with tooltips preserved.
- **Queue dock** (`340px`): header badge, search field, hover/active rows with
  slim accent bar and drag handles.
- **Mobile** mini player is a floating rounded capsule with gradient play
  action; bottom navigation and headers use the same pill language.

## Screen refresh

- **Home / charts**: "发现音乐 · 各音源实时榜单" intro, spotlight `#1` card with
  gradient surface, compact rank rows, rounded chart grid cards, hero block and
  a contained hot-songs section.
- **Search**: rounded search field, gradient send button, pill tab bar, rounded
  history/suggestion chips, gradient link-parser notice, rounded hot rows and
  aggregated results with larger covers.
- **Player / lyrics**: blurred cover backdrop retained; artwork uses 28px radius
  with accent glow; glass source/quality pill; gradient play button; bottom
  actions are rounded tiles with active tint; desktop lyrics pane sits in a
  rounded glass panel. `player_page.dart` was split to
  `player_page.controls.dart` (and existing `player_page.widgets.dart`) so no
  file exceeds 1,500 lines.
- **Library**: larger heading, pill segmented tabs, accent gradient artist
  avatars, accent-tinted group headers, updated collection/new-playlist cards.
- **Playlists / detail**: playlist/album header with accent type pill, 108px
  artwork, pill "播放全部" button; shared playlist cards.
- **Settings**: 24px pane titles, pill nav items, rounded section cards,
  refreshed switches and theme preview cards matching the new palettes.
- **Toolbox**: rounded `ToolPanel` surfaces and `ToolNotice` banners shared
  across all tabs.
- **Downloads, history, duplicates, login**: updated through shared cards,
  tiles, buttons, inputs and dialogs; login QR card/icon follow the tokens.

## Motion, focus and accessibility

- Page transitions fade with a small rise (`180ms easeOutCubic`).
- Hover/press/selected states use accent or elevated-surface tints with 120–
  200ms animations; key animated containers honour reduced motion via
  `AppMotion.resolve`.
- Tooltips, keyboard shortcuts (`Ctrl F`, `Ctrl P`, `Esc`, arrows) and
  accessible labels are preserved from previous releases.
- Material controls retain default focus traversal; the theme supplies a
  visible accent focus overlay.
- Touch controls keep Material minimum tap targets; desktop icon buttons stay
  at 34–38px with hover feedback.

## Verification

- `flutter analyze --no-fatal-infos`: no errors or warnings.
- `flutter test`: the existing 187 tests plus `ui_refresh_test.dart` (6 tests)
  covering light and dark surface roles, reduced motion, light-theme transport
  bar, queue panel search, home at phone/desktop widths and player page in both
  themes.
- Manual smoke on the Windows release build walks the top-level destinations
  (charts, playlists, library, toolbox, settings), search with live results,
  playback with advancing progress and lyrics, queue collapse/reopen, library
  multi-select and the toolbox hand-off sheet (two selected files prefill the
  convert tab), and the toolbox capability probe against the rebuilt core.
- Screenshots captured from the Windows desktop build (2560×1600 @150%, resized
  to 1600px wide) live under `docs/design/`:
  - `home-dark-desktop.png` — home/charts, dark, queue dock open
  - `home-light-desktop.png` — home/charts, light, queue dock open
  - `library-light-desktop.png` — library/local table, light
  - `settings-light-desktop.png` — settings/general, light
  - `player-light-desktop.png` — player with desktop lyric pane, light
