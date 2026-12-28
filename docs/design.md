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
- `DetailHeroHeader`, `PlayAllButton`, `SecondaryPillButton`, `RankNumber`,
  `TrackMoreButton` – shared artwork-led detail header (108px cover, accent
  type pill, 26px title, meta line), stadium action pair and ranked track-row
  affordances used by playlist, album, collection and artist pages.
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

The persistent shell follows the same floating Ink Glass panel language as the
pages: every chrome surface uses `context.shellPanelDecoration()` /
`ShellPanel` (surface fill, 1px `subtleBorder`, rounded corners, soft shadow)
with 12px canvas gutters between pieces. No region mixes the old borderless
flat split-pane look with the new bordered cards.

- **Desktop sidebar** (`236px` expanded / `78px` collapsed): grouped
  "发现 / 音乐库" navigation, animated pill active states, gradient Agent card,
  all inside the shared bordered panel.
- **Desktop top bar** (`60px`): floating bordered panel with brand wordmark,
  toggle, search pill with `Ctrl F` keycap, theme popup and compact action
  buttons; the search pill uses the subtle fill instead of a second white card
  on the light panel.
- **Desktop transport deck** (`90px`): floating bordered panel with margin from
  the window edges; theme-aware surface, gradient progress hairline, gradient
  circular play button, now-playing block, time/volume/queue controls with
  tooltips preserved.
- **Queue dock** (`340px`): floating bordered panel with header badge, search
  field, hover/active rows with slim accent bar and drag handles; row hover
  uses an accent tint so it stays visible on the white light panel.
- **Update / tools pills** use the same panel fill, border, radius and shadow
  as the deck so transient chrome does not fall back to one-off surfaces.
- **Mobile/narrow chrome** uses full-bleed `GlassBar` strips instead of
  floating cards: phone headers, the library tab strip, and the single bottom
  `PhoneBottomChrome` surface shared by the mini player and `PhoneDock`. The
  chrome uses a nearly solid canvas-tinted fill so scrolled content never shows
  through behind titles, with a hairline `subtleBorder` and soft edge sheen to
  keep it anchored to the page; high-contrast mode uses a fully solid strip. The
  mini player keeps its tap/swipe-to-skip/swipe-up gestures, dock items dip on
  touch-down, and routed detail pages reuse the same docked strip.

## Screen refresh

- **Home / charts**: "发现音乐 · 各音源实时榜单" intro, spotlight `#1` card with
  gradient surface, compact rank rows, rounded chart grid cards, hero block and
  a contained hot-songs section. Section headings use 18px titles with a
  trailing "see all" chevron on `更多榜单`; "更多榜单" and "继续聆听" are
  Google Play-style horizontal shelves with square covers, title and metadata
  underneath (recent songs are capped at 12 and resume from the tapped row).
- **Search** (v1.4.0 refresh): SectionCard search hero with a subtle-filled
  field and gradient send button, an underlined icon tab pill bar, and
  SectionCard groups for recent searches, hot songs, suggestions and the link
  notice. Results start with per-source status chips (counts plus error state)
  and a partial-source warning banner, then a toolbar with the summary and an
  "智能聚合 / 按来源" pill toggle. Aggregated rows live in one card and surface
  preview/VIP/invalid flags and cleaned Bilibili display fields; "按来源" renders
  every raw provider row inside its source card (errors included) so no row is
  hidden by dedupe. Playlist/album tabs use a responsive card grid with source
  headers. Loading skeletons, empty states and full-error retry cards are
  checked in light/dark at phone and desktop widths; `search_page_test.dart`
  covers counts, partial errors, both views and the empty/error states.
- **Player / lyrics**: blurred cover backdrop retained; artwork uses 28px radius
  with accent glow; glass source/quality pill; gradient play button; bottom
  actions are rounded tiles with active tint; desktop lyrics pane sits in a
  rounded glass panel. `player_page.dart` was split to
  `player_page.controls.dart` (and existing `player_page.widgets.dart`) so no
  file exceeds 1,500 lines.
- **Library**: larger heading, pill segmented tabs, accent gradient artist
  avatars, accent-tinted group headers, updated collection/new-playlist cards.
- **Playlists / detail**: playlist/album and local collection pages share
  `DetailHeroHeader` (accent type pill, 108px artwork, 26px title, meta line),
  the `PlayAllButton` / `SecondaryPillButton` stadium action pair (播放全部 /
  随机播放) and `RankNumber` + `TrackMoreButton` ranked rows. Playlist grids
  lift on hover like search/artist cards; section headings are 18px.
- **Settings**: rebuilt as a six-section control centre (通用 / 播放 / 音源与账号 /
  音乐库与下载 / 系统与集成 / 关于与更新). The old page mixed About, updates,
  desktop integration and keyboard shortcuts into 通用, and its search only
  filtered category names. Now:
  - Every meaningful control has a search index entry; searching matches titles,
    subtitles, category names and bilingual keywords, shows a result list with
    section breadcrumbs, and tapping a result switches section and scrolls its
    anchored row into view.
  - Shared primitives were lifted into a consistent surface system: 44px pane
    icon tiles, 26px headings, 18px cards with soft shadows, 42px nav pills,
    58px rows, 44×26 switches, 40px segmented controls, pill chips, status
    badges, card footers and action buttons. `Switch.adaptive` in sources was
    replaced by the shared switch.
  - 通用 is now appearance (larger theme preview cards with a mock sidebar, top
    bar and content card) and interaction only; the placeholder "still designing"
    note was removed.
  - 播放 uses chip presets plus a ten-band vertical equaliser (ten bands in a row
    on wide cards, two rows of five on narrow ones), short crossfade segments and
    a status badge for an active sleep timer.
  - 音源与账号 adds source avatars, uniform switches, status badges and a
    rebuilt account action sheet; source rows note preview-only and
    login/VIP-gated limits; 音乐库与下载 exposes the v1.8 quality profiles
    (`compact`/`standard`/`high`/`lossless`/`best`), target format compatibility
    (including MP3-only guidance for TF cards/cars/MP3 players), typical size
    hints and stops overwriting settings when directory settings are saved.
    Playback quality is an independent profile in 播放; the song/source sheet
    shows actual current format/bitrate/size, live runtime tiers and formats
    from `/api/v1/qualities`, plus preview/login hints; download rows show actual
    format/bitrate/size, downgrade/transcode warnings and fallback source,
    while the long-press download action offers a one-off override picker.
    Shared picker, settings, sheet and download-tile tests run in light/dark
    at phone and desktop widths.
  - 系统与集成 groups Windows startup/desktop lyrics, Android notifications,
    desktop keyboard shortcuts and local-core diagnostics by platform instead of
    burying them in 通用; 关于与更新 gets a brand hero card, update card, Star
    card and open-source links.
  - Wide layouts use a 236px category column with live search; narrow layouts
    keep the pinned category chip strip and switch to a scrollable result list.
    Shared widgets use `AppRadius`/`AppSpace`/`AppMotion` and theme-aware roles
    throughout.
- **Toolbox**: rounded `ToolPanel` surfaces and `ToolNotice` banners shared
  across all tabs. v1.6.0 updates the convert tab with Ink Glass preset chips
  and a save-preset dialog, adds a themed drag-and-drop overlay and the
  bundled-ffmpeg source line, and keeps light/dark, loading/empty/error states
  on shared primitives.
- **Downloads, history, duplicates, login**: updated through shared cards,
  tiles, buttons, inputs and dialogs; login QR card/icon follow the tokens. The
  download center adds a Play-style overview card above the status filters
  (active/done task count, saved size, failure count and a single completion
  progress bar) whenever tasks exist.
- **Data-fidelity audit** (v1.4.0): detail/list relays keep raw provider rows
  untouched and return additive `source` context; `DownloadTask`,
  `DownloadEnqueueResult`, `PlayInfo`, QR login and history models retain every
  backend field plus raw JSON. Consuming pages (`search`, `downloads`,
  `history`, `playlists`/detail and `login`) were reviewed against the
  expanded models and keep their shared Ink Glass primitives in light/dark at
  phone/desktop widths; CLI `history` and grouped `--songs-json` use display
  helpers and group source context without rewriting provider objects.

## Progressive refresh

The v1.3.0 refresh was the visual baseline, not a one-time complete polish
pass; the screen list above records what exists, not that every detail is
finished. Settings was rebuilt in v1.3.1 and the desktop shell chrome was
unified on bordered floating panels in the following pass. From v1.4.0 on, each
API change includes a review of the page that consumes it, and dedicated
polish passes cover a small set of pages at a time. Each pass checks the page
in light and dark themes at phone and desktop widths, with empty/loading/error
states and real provider data, then updates this document and its screenshots.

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
- `flutter test`: 214 tests, including `ui_refresh_test.dart` (7 tests),
  `settings_page_test.dart` (5 tests), `search_fidelity_test.dart` (5 tests),
  `search_page_test.dart` (3 tests), `download_task_test.dart`,
  `playlists_page_test.dart` and `api_client_test.dart` covering light/dark
  surface roles, reduced motion, light-theme transport bar, shared bordered
  shell panels, queue panel search, home at phone/desktop widths, player page
  in both themes, settings search ranking, settings shell at phone/desktop in
  light/dark, row-level search jumping across sections, the empty search state,
  every section opening without overflow, raw/derived search model
  round-trips, expanded QR/download/detail/play models, and the refreshed
  search page in light/dark at phone/desktop with aggregation, raw source rows
  and partial-source errors; v1.6.0 adds toolbox preset/drop tests
  (`toolbox_page_test.dart`, `tool_presets_test.dart`).
- `go test ./...`: includes `search_fidelity_test.go` in the API and CLI
  packages, comparing raw provider fixtures field for field through HTTP and
  MCP JSON, plus derived ranking preview rules and the additive detail relay
  audit (`TestDetailRelaysLeaveRawProviderFieldsUntouched`).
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
  - `settings-light-desktop.png` — settings/general, light, redesigned shell
  - `settings-dark-desktop.png` — settings/general, dark, redesigned shell
  - `player-light-desktop.png` — player with desktop lyric pane, light

## Device export flow (v1.9.0)

The M8/M9 refresh adds an "导出到设备" flow rendered in the Ink Glass system:
a modal sheet (`showExportSheet`) and a sixth desktop toolbox tab share
`ExportFlow` (`export_flow.dart` + `export_flow_widgets.dart`). Cards use the
standard rounded bordered surface, accent pills for preset/bitrate/layout
choices, amber warning banners for non-universal presets or insufficient
space, and honest error/loading states.

- Presets show live availability/reasons; custom presets can be saved/deleted.
- Destination folder picker/manual path, optional name, three folder layouts,
  and switches for embedded cover, `.lrc`, `.m3u8` and ASCII-safe filenames.
- Plan card shows resolved/duplicate/failed counts, estimated size, free space,
  warnings and per-item decision/output preview. Insufficient space requires
  explicit confirmation before starting.
- Running job card shows progress, cancel, per-item stages/decisions/errors,
  actual size, retry-failed, open folder and manifest/playlist paths.
- Entry points: library multi-select batch bar, song actions menu, local
  collection menu, online playlist/album menu, chart songs page header,
  downloads page header and finished download rows, plus the toolbox tab with
  selectable sources. All touched pages reuse the same flow and refresh export
  state through `ExportService` (`export.*` events/polling).
- Layouts are checked in light/dark at 390px phone and wide desktop widths;
  content scrolls in a `ListView`/bottom sheet so neither width overflows.


## Capability truth refresh (v1.10.0)

Source-aware surfaces now derive controls from the core capability registry
(`SourceInfo` detailed booleans and `SourceStatus`) instead of hard-coded
source ids:

- **Home / Toplists**: source chips include only sources implementing charts
  (and hot songs for Home); when none are enabled, one `EmptyState` explains
  why and offers 「去音源设置」.
- **Playlists**: mode toggle appears only when recommend and/or category
  sources exist (auto-selects the available mode), source pills are per-mode,
  platform user playlists appear only for capable sources, and unsupported
  requests are never issued.
- **Search**: per-type filter chips only list sources supporting that search
  type; the landing page shows a compact capability/status card sourced from
  `/api/v1/sources/status` (caveats, preview-only/login hints, refresh) and link
  parsing hides/refuses when no enabled source supports it.
- **Player / song actions**: source-switch section and action appear only when
  another search-capable source exists; preview-only songs show an honest
  「仅提供试听片段」 row instead of a download action.
- **Settings**: source rows show compact capability summaries and caveats;
  account groups split QR login, cookie login and public/no-login sources,
  with login affordances hidden for no-login providers and QR flows derived
  from `qrLoginTypes` (QQ + WeChat).
- All states were checked in light/dark at phone (390px) and desktop widths;
  synthetic capability widget tests cover unsupported chips/modes/sections and
  assert no request is made for unsupported features.


## Hardening pass (v1.11.0)

- Search partial results now show a compact 「重试失败音源」 action next to the
  warning banner; it retries only failed sources without hiding successful raw
  groups. Loading spinner and disabled state follow the Ink Glass pill/button
  styles.
- Raw API errors are rendered with hint/nextAction where available by CLI/MCP;
  the unversioned `/api` alias was retired in v2.0.0 so `/api/v1` is the only
  API surface.
- Reviewed layouts in light/dark at phone (390px), narrow desktop and wide
  desktop through the existing widget suites plus new capability/retry tests;
  no fixed-chrome overflow or skeleton mismatch was introduced by the extra
  status/filter rows.


## Mobile toolbox pass (v2.0.0 / M12)

- 工具 is now a top-level phone tab (5th bottom-navigation destination) and
  remains a desktop sidebar item. The mobile layout uses a plain tab column
  (no second mini player), a wrapping pill toolbar for
  格式转换/编码修复/剪辑/视频转音频/导出到设备/任务, and drag-and-drop only on
  desktop platforms.
- Capability UI is engine-neutral: `available` plus `engine`/`platform`/
  `engineVersion` show either bundled/system ffmpeg or 平台编解码器 (Android
  MediaCodec / iOS AVFoundation). Convert/extract auto-select the first
  available output format (M4A on phones where MP3 is unavailable); disabled
  formats show the engine reason. Trim '保持原格式' falls back to an available
  format and the predicted output name matches it.
- Local song menus on phones now expose 「用工具箱处理」, and library multi-select
  shows the toolbox batch action on every screen size. Job cards keep the Ink
  Glass panel/pill styling, with notes/cancel states flowing from the shared
  job queue.
- Reviewed light/dark at 390px phone width through the widget tests plus a new
  phone-toggle/M4A fallback test; no overflow or duplicate mini player.

## Phone toolbox polish (post-v2.0.0)

- Fixed the phone bottom bar: the destination slot was clamped to the
  four-tab range, so opening 工具 (slot 5) highlighted 设置 instead. The
  mapping now lives in `shell_navigation.dart` as `phoneTabOrder` /
  `phoneNavSlot`, covered by `shell_navigation_test.dart`.
- The toolbox tab row no longer wraps into three rows at 390px. Phones get
  one horizontally scrollable pill row (`_TabStrip`) that keeps the selected
  tool visible when a drop or library request switches tabs; wide windows
  keep the wrapping row.
- Reviewed on the real Windows build at 390 logical px and wide desktop in
  the light theme; the dark theme stays covered by the widget suites.

## Phone touch and text-scale pass

- Touch platforms (`isMobilePlatform`) no longer depend on hover: download
  row actions (remove/cancel/retry/export) and history row menus stay visible,
  and the home chart spotlight opens song actions on long-press as well as
  right-click.
- `SongTableRow`/`SongTableHeader` drop the album and file columns below the
  desktop breakpoint and fold format/size into the artist line, so the phone
  grouped library keeps a readable title instead of ~18dp.
- Small targets were raised: download row icons (32dp), mini player buttons
  (40dp), library group play (40dp), local-library overflow (40dp), search
  clear (36dp), update pill actions (36dp); the library tab labels moved from
  10.5 to 11.5sp and player action labels to 11sp, and the phone player uses
  20dp side padding.
- The duplicates footer wraps its caption instead of overflowing.
- Library tab pills now size the indicator from the full tab slot with an 18dp
  strip inset: the selected accent capsule wraps `本地 N` with 28dp of
  horizontal room and aligns to the 20dp content margin instead of clipping
  white label edges.
- `SearchPage` paints `scaffoldBackgroundColor` instead of a transparent
  canvas (Android showed the raw black window behind light cards and the
  status bar icons disappeared); `themedSystemUi` also paints the theme canvas
  behind every route.
- Dense song lists respect the text scale: fixed grid extents use
  `songRowExtent(context)` and the single-column phone list keeps intrinsic
  row heights, verified on the emulator at 1.3x font scale (no RenderFlex
  overflow) and covered by `responsive_test.dart`.

## Phone settings drill-down (post-v2.0.0)

- Narrow windows no longer pin a horizontal category chip strip over the
  content. The settings home is now a first-level catalog: grouped cards
  (偏好 / 内容 / 应用) with the section icon, label, one-line description and a
  chevron. Tapping a card opens that section: the pinned bar shows the back
  arrow and the section title, and the section drops its own icon/title/
  subtitle heading (its action, such as 重置本页, stays at the top of the
  content through `SettingsPaneScope`).
- The search field stays available in both levels, so a query can jump from
  anywhere to a matching setting; clearing it returns to the open section.
- Wide windows keep the 236px category column and the two-pane layout.
- `PageHeaderBar` gained an optional `leading` action, and
  `SettingsSection` carries its catalog description.

## Queue loudness (v2.0.x)

- Loudness normalisation gained a `queue` mode: the core measures every local
  track in the current play queue and returns one shared gain
  (`POST /api/v1/loudness/queue`), preserving relative dynamics inside a
  playlist instead of leveling each song to an absolute target. Streams in the
  queue keep the engine filter on desktop; mobile uses attenuation only.
- The current mode and applied gain appear as a tappable chip beside the queue
  stats in both the desktop queue dock and the phone queue sheet, with a menu
  to switch mode without opening settings. Settings 播放 offers 关闭 / 按曲目 /
  按队列 / 按专辑.

## Player stage and lyric identity (post-2.0.x)

The player and lyrics pages are the product's signature surfaces; they use the
same Ink Glass tokens but get an expressive core instead of a generic album
cover + progress template:

- **Island artwork** (`island_artwork.dart`): the cover is clipped into a
  deterministic organic "sound isle" contour with a soft accent halo and glass
  rim. While playing, only the contour drifts slowly (40s per revolution) while
  the artwork stays upright; pausing morphs it into a rounded square tile.
  Reduced-motion disables rotation and morphing. Desktop, phone and lyrics
  share the artwork language.
- **Lyric-first phone player**: between the title and progress sits a live two
  line lyric preview (`player_lyric_preview.dart`): current line fills word by
  word in the accent colour and the next line stays quiet; tapping opens the
  full lyrics stage. Long-press 2x speed, double-tap like and swipe-to-skip stay
  intact.
- **Top source pill**: beside the source badge, the pill now shows the actual
  resolved stream (`OGG 640k`, `FLAC 无损`, from `playInfo.ext` and bitrate),
  still opening the unified source/quality sheet.
- **Top bar slots**: the player header is a three-part row (back button,
  flexible middle, trailing actions). Source/quality pills and automatic
  fallback notices stay inside the middle slot: the fallback label is the short
  `已自动切换到 音源 · 版本不同` (ellipsized when narrow) and the full
  `已自动切换到 音源：歌手 - 歌名` detail lives in the tooltip, so long track
  titles never sit under the back or more buttons.
- **Lyrics stage** (`lyrics_page.dart`): cover and song identity move into a
  compact top bar with the correction/more actions, so the reading surface is
  full height. The active line grows and fills word by word using the shared
  `LyricWordText` widget; distance from the active line drives size and opacity.
  Pinch-to-resize now captures its base size at gesture start and shows a
  transient `歌词字号` HUD. The bottom transport is a floating glass deck with
  elapsed/total time, gradient progress, favorite, prev/play/next, and the
  single playback-mode cycler (sequential / repeat-all / repeat-one / shuffle).
- Desktop inline lyrics use the same progressive word fill and accent active
  line. Empty/loading lyric states keep an explicit hint to switch source or
  complete lyrics online.

## Download version picker

- Single-song download actions (player bottom action and song action sheet)
  open `download_version_sheet.dart` instead of silently using the global
  profile. It probes `GET /api/v1/qualities` for the song's source and lists
  the actual runtime tiers in provider order: label, container format (QQ often
  OGG), kbps when published, estimated size from duration × bitrate, and a VIP
  marker. Tiers without kbps/lossless metadata show `FLAC · 无损` honestly
  instead of inventing a size.
- The initial row follows the remembered `downloadTier` or the global
  `downloadProfile` (compact → smallest, lossless → lossless, best → provider
  default). A "以后都用这个版本" toggle persists the exact tier as
  `settings.downloadTier`; one-off selections do not change settings. When the
  source exposes no tiers, needs login, or the probe fails, the sheet explains
  why and offers "按全局偏好下载" (preview-only sources never offer a broken
  full download).
- `downloadTier` is shared with the core, CLI (`--download-tier`), MCP
  `update_settings`, and OpenAPI. The core lets a pinned tier win over the
  generic profile/format; explicit request overrides still win. Settings →
  音乐库与下载 shows the remembered tier with a clear action and search entry.
- Batch downloads (collection/playlist/toplist headers) keep using the saved
  global policy directly.

## Listening history and statistics

- The player bridge reports state on phones too (state/heartbeat only; desktop
  keeps external long-poll transport), so the embedded core records the same
  history on mobile and desktop. `ApplyPlayerState` feeds a listening tracker
  that sums bounded audible progress, keeps a session across pauses, and
  finalizes completion/skip metadata on track change, stop or disconnect;
  `history_sessions` persists it alongside the existing `history` table.
- **History page (`history_page.dart`)**: the 我的 header now has a dedicated
  `Insights` action opening `HistoryPage(initialTab: 1)` while the history icon
  opens recent plays. Timeline rows show `听完 3:01` / `听 0:15` beside the
  artist when listening data exists; legacy core rows still render unchanged.
- **Stats dashboard**: range pills (`全部` / `近 30 天` / `近 7 天`) drive
  `/api/v1/stats?days=…&tzOffset=…` with a subtle opacity-only loading state
  and inline retry on failure. A gradient Ink Glass hero shows the selected
  range's listening time, average per play, today/week chips, followed by
  three stat cards, completion-rate progress, a 7-day bar chart, a 24-hour
  listening rhythm, ranked artists/albums with proportional accent bars, and
  source distribution chips. Empty ranges keep an explained empty state.
- **Additive API**: `/api/v1/stats` adds `totalListenedSeconds`,
  `todayListenedSeconds`, `weekListenedSeconds`, `todayPlays`, `weekPlays`,
  `activeDays`, `completedPlays`, `skippedPlays`, `completionRate`,
  `topArtists`, `topAlbums`, `topSources`, `daily` and `hourly`; `HistoryEntry`
  adds `id`, `listenedSeconds`, `durationSeconds`, `completed`, `skipped`.
  Existing keys (`totalPlays`, `uniqueSongs`, `top`) remain compatible.

## Backup and restore

- **Settings -> 通用 -> 数据与备份** (`backup_card.dart`): two rows (导出备份 / 从备份恢复) in the shared `SettingsSectionCard`, with a search entry (`backup`) and inline busy spinners on the active row. Export builds the JSON via `GET /api/v1/backup` and saves it with platform file IO: desktop native save dialog (`file_selector`), Android MediaStore `Download/Soundisle` via the `exportDocument` bridge, iOS app Documents exposed in Files (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`). Import opens a JSON file, validates the `soundisle-backup` envelope locally, confirms the additive merge, posts to `POST /api/v1/backup`, refreshes settings and collections, and shows a summary dialog (or an inline failure message); invalid/foreign files fail before any request.
- **Backup bundle (`backup.go`, `backup_models.dart`)**: format `soundisle-backup`, `schemaVersion: 1`, portable settings subset, collections and history. Cookies, download folder, asset cache and extra music directories are omitted; restores keep the target machine's paths and cookies. Regular playlists still accept only local songs; favorites accept any source. Import is idempotent and additive (playlists match by id then name, songs by source + id, history by source + id + playedAt with listening metadata). Newer schema versions return 422; malformed documents return 400 without changing state.
- **CLI**: `soundisle-cli backup export [--out FILE]` (pure JSON on stdout without `--out`) and `backup import <FILE|->` with `--json` summaries, documented in `docs/agent-cli.md` and the bundled skill.

## Artist page

- **Client-derived over raw search** (`artist_page.dart`): song and album searches reuse `GET /api/v1/search` with only enabled sources that support that type (`search_song` / `search_album`); no provider row is mutated, re-ranked in the API or hidden by a new endpoint. Rows are read from the raw source groups in provider order, matched by artist/creator fields, and deduped by `song.key` / `playlist.key` for display. Sparse provider metadata falls back to the returned rows instead of showing an empty page.
- **Layout**: an Ink Glass header with a circular artist avatar (song cover, then album cover fallback), name, live counts and the shared `PlayAllButton` / `SecondaryPillButton` pair. Top songs use `SongTile` with `RankNumber` and `TrackMoreButton` in a one/two-column `SliverGrid`; albums sit in a horizontal Google Play-style shelf of `PlaylistCard`s (136px phone / 156px desktop) that opens album detail. Phone uses the compact header; desktop keeps the pill label and wider actions.
- **States**: loading skeleton; full error with retry when both requests fail; empty state when no rows exist; inline section errors when only songs or albums fail; a partial-source notice listing failed providers while successful rows remain visible. Failed-source and inline retries reload both groups.
- **Entry points**: player artist links replace the player route with `ArtistPage` via `openContentFromPlayer`; the song action sheet adds 查看歌手 (first non-placeholder artist); 常听歌手 rows in the stats tab are tappable with a chevron and push the same page.

## Daily mix on home

- **Card**: `_DailyMixCard` in `home_page.widgets.dart` sits directly under the `_SoundShoreHero` on every home layout, with a gradient icon tile, title 每日推荐, a tabular track-count pill, one-line adaptive subtitle (根据收藏与最近播放生成 / 由今日榜单与热门填充), and a tooltip-labeled 播放 button. It is full-width and compacts its icon/padding under 420dp.
- **Assembly**: `home_page.dart` calls the existing `buildDailyMix` in the build pass with `app.favorites?.songs`, `app.recentSongs`, and already-loaded `_featured` + `_hot` as filler, seeded by `DateTime.now()` so the order is stable for the calendar day. No extra API request is made; if there are no candidates the card is omitted entirely.
- **Playback**: the button calls `playSongList(context, mix, 0)`, replacing the queue with the day's mix and starting the first track through the normal player route.

## Mobile local audio import

- **Picker and copy**: `LocalAudioImport` (`local_import.dart`) keeps the local library endpoint unchanged: selected audio is copied into the existing app-private download directory and a normal rescan picks it up. Android uses `ACTION_OPEN_DOCUMENT` in `MainActivity` (`importPickedAudio`) to stream each URI to a staged `picked-*.import` file in the background, so large FLAC/WAV files are never buffered in memory; iOS uses the system document picker from `file_selector` and the same Dart staging/copy helper.
- **Duplicate rules**: an existing target with the same basename and byte size is skipped; same basename with a different size gets ` (1)`, ` (2)` …; only the eight library audio extensions are accepted, other picks are counted as failed. Every copy finishes as a rename from `.import`, so interrupted imports never appear as truncated tracks.
- **Entry points and feedback**: the local-library empty state, both local overflow menus, and Settings -> 音乐库与下载 expose 「从设备导入音乐」 only on Android/iOS; the row/button shows a busy spinner, and the snackbar reports imported/skipped/failed counts (a cancelled picker is silent).

## Sharing (v2.4.0)

- **Formatters**: `share_service.dart` builds plain text for one song (title - artist, album, source, link) and for playlists/collections (name, description, source/count, numbered tracks capped at 50 plus `…等 N 首`).
- **Transport**: Android registers `app.soundisle/share` and opens an `ACTION_SEND` text chooser; iOS presents `UIActivityViewController` from the top view controller with an iPad popover anchor. Other platforms copy the text to the clipboard, and the UI snackbar says whether the system sheet opened or text was copied.
- **Entry points**: song action sheet 「分享歌曲」, online playlist/album more sheet 「分享歌单」, and local collection more sheet 「分享歌单」. Failures stay inline as a snackbar and never block playback or collection edits.

## First-run onboarding (v2.4.0)

- **Gate**: `MusicApp` wraps `AppShell` in `OnboardingGate`. It reads `ui.onboarding_seen_v1` from `shared_preferences`; returning users go straight to the shell, while a first launch shows the tour. Skipping or finishing sets the preference and swaps to the shell without restarting the app. Preference read/write failures never keep the app behind the gate.
- **Tour**: `OnboardingPage` is a three-slide `PageView` over the shared solid `SonicShoreBackground` (extracted from the shell): local-first data ownership, multi-source playback/quality/TF-card export, then phone import/share plus CLI/MCP/API. Each slide pairs a glass hero visual and floating icon badges with an eyebrow pill, title, body copy and capability chips; wide layouts place visual and copy side by side, phones stack them in a scrollable column.
- **Controls and motion**: top-right 跳过, bottom 上一步/下一步 and 开始使用, animated page dots that collapse to zero duration when the platform disables animations, and the same light/dark Ink Glass tokens as the shell.

## Background task hardening (v2.4.0)

- **Android keepalive**: `BackgroundTaskService` is a `dataSync` foreground service with a low-importance silent notification. Dart `BackgroundWorkService` toggles it when download or export jobs are active, so the embedded Go core can keep running after the UI is backgrounded. The notification is removed when active work drains.
- **Resume catch-up**: returning to the foreground refreshes collections, download state and export jobs (`AppShell` lifecycle), and `AppState.resumeBackgroundTasks()` re-syncs download polling/export. This covers missed progress while timers were paused in the background.
- **Scope**: this is process keepalive and state refresh, not a WorkManager job scheduler; iOS has no equivalent foreground service here and still relies on normal foreground execution plus resume refresh.

