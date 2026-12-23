import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../../core/window_actions.dart';
import '../../core/word_lyric.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/bilibili_meta_dialog.dart';
import '../widgets/common.dart';
import '../widgets/download_version_sheet.dart';
import '../widgets/island_artwork.dart';
import '../widgets/local_assets_sheet.dart';
import '../widgets/lyric_word_text.dart';
import '../widgets/loudness_chip.dart';
import '../widgets/player_lyric_preview.dart';
import '../widgets/player_route.dart';
import '../widgets/song_tile.dart';
import 'lyrics_page.dart';
import '../widgets/source_quality_sheet.dart';
import '../widgets/swipe_to_skip.dart';
import 'artist_page.dart';
import 'downloads_page.dart';
import 'search_page.dart';

part 'player_page.widgets.dart';
part 'player_page.controls.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, this.inShell = false});

  /// True when the wide desktop shell renders this page inside its content
  /// area, keeping the navigation rail, docked queue and transport bar. The
  /// page then delegates closing and the playlist to the shell.
  final bool inShell;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  /// Speed to restore when the long-press speed burst ends.
  double? _speedBeforeHold;
  bool _showLyrics = false;
  double? _dragValue;
  final ScrollController _lyricController = ScrollController();
  int _lastLyricIndex = -1;
  bool _draggingLyrics = false;

  /// Text of the transient pill under the top bar; see [_notice].
  String? _noticeText;
  Timer? _noticeTimer;

  /// Height of the row drawn by [_topBar], used to hang the notice pill just
  /// below it.
  static const double _topBarHeight = 52;

  /// Closes the page the same way it was opened: back to the tab content in
  /// the desktop shell, or pop the full-screen route on narrow layouts.
  void _close() {
    if (widget.inShell) {
      context.read<AppState>().setNowPlayingOpen(false);
    } else {
      Navigator.of(context).pop();
    }
  }

  /// Shortcut hints only make sense in the desktop layout; a phone showing
  /// "Ctrl + ←" on long-press would be noise.
  String? _desktopHint(BuildContext context, String text) =>
      MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop ? text : null;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _lyricController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final app = context.watch<AppState>();
    final song = player.current;
    if (song == null) {
      // Playback can end outside this page (e.g. "stop" on the notification),
      // which clears the controller while the page is still on screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.inShell) {
          context.read<AppState>().setNowPlayingOpen(false);
        } else {
          // Also closes the queue sheet, which may sit above this page.
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      });
      return const Scaffold(body: SizedBox.shrink());
    }
    final displayed = player.audibleSong ?? song;
    final cover = app.api.coverUrl(displayed.cover, source: displayed.source);
    final screen = MediaQuery.sizeOf(context);
    final artSize = (screen.shortestSide * 0.76).clamp(240.0, 420.0);

    final background = Theme.of(context).scaffoldBackgroundColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty)
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
              child: Opacity(
                // A lighter wash keeps dark text readable over bright covers.
                opacity: dark ? 0.55 : 0.32,
                child: CachedNetworkImage(
                  imageUrl: cover,
                  fit: BoxFit.cover,
                  // A blurred backdrop throws detail away, so decoding the
                  // full-resolution cover only wastes texture memory and can
                  // crash the Windows engine when the route is popped.
                  memCacheWidth: 512,
                  filterQuality: FilterQuality.low,
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  background.withValues(alpha: 0.4),
                  background.withValues(alpha: 0.8),
                  background,
                ],
                stops: const [0, 0.55, 1],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: kListMaxWidth),
                    child: _topBar(context, song, displayed, app, player),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // The shell already provides the transport bar and the
                      // docked queue, so an embedded page can split into
                      // artwork and lyrics earlier than a full-screen one.
                      final wide =
                          constraints.maxWidth >=
                          (widget.inShell ? 620 : AppBreakpoints.desktop);
                      if (wide) {
                        // Wide desktop: large artwork on the left and a
                        // permanent lyric pane on the right, like
                        // MusicPlayer2's now-playing view. The play queue is
                        // the shell's dock, toggled from the top bar or the
                        // transport bar.
                        final inset = widget.inShell ? 20.0 : 48.0;
                        final gap = widget.inShell ? 24.0 : 40.0;
                        final artSize = math.min(
                          (constraints.maxHeight * 0.36).clamp(220.0, 340.0),
                          constraints.maxWidth * 0.36,
                        );
                        return Padding(
                          padding: EdgeInsets.fromLTRB(inset, 8, inset, 20),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                flex: 5,
                                child: Center(
                                  child: SingleChildScrollView(
                                    physics: const BouncingScrollPhysics(),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 520,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _artwork(
                                            context,
                                            displayed,
                                            cover,
                                            artSize: artSize,
                                            compact: false,
                                          ),
                                          const SizedBox(height: 22),
                                          _titleRow(
                                            context,
                                            displayed,
                                            app,
                                            player,
                                            large: true,
                                          ),
                                          // The shell's transport bar already
                                          // has the seek bar and the transport
                                          // buttons.
                                          if (!widget.inShell) ...[
                                            const SizedBox(height: 14),
                                            _progress(context, player, song),
                                            const SizedBox(height: 6),
                                            _controls(context, player),
                                          ],
                                          const SizedBox(height: 12),
                                          _bottomActions(
                                            context,
                                            player,
                                            app,
                                            song,
                                            allowLyricsToggle: false,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(width: gap),
                              Expanded(
                                flex: 4,
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    14,
                                    18,
                                    6,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerLow
                                            .withValues(
                                              alpha:
                                                  Theme.of(context)
                                                          .brightness ==
                                                      Brightness.dark
                                                  ? 0.62
                                                  : 0.82,
                                            ),
                                        AppColors.accent.withValues(
                                          alpha:
                                              Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? 0.08
                                              : 0.05,
                                        ),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.xl,
                                    ),
                                    border: Border.all(
                                      color: AppColors.accent.withValues(
                                        alpha: 0.14,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _lyricsHeader(context, player),
                                      const SizedBox(height: 6),
                                      Expanded(
                                        child: _lyricsView(context, player),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      final compact = constraints.maxHeight < 560;
                      final topPadding = compact ? 4.0 : 10.0;
                      final shownArtSize = compact
                          ? math.min(artSize, constraints.maxHeight * 0.48)
                          : artSize;
                      final available = constraints.maxHeight - topPadding - 12;
                      // Let the column fill the whole viewport and spread its
                      // sections out, so tall phones do not leave an empty band
                      // at the bottom. Short screens still scroll normally.
                      // Swipe-to-skip is limited to the artwork/lyrics: wrapping
                      // the whole page made the horizontal drag recognizer
                      // compete with the controls below and swallow their taps.
                      return SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(20, topPadding, 20, 12),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: available > 0 ? available : 0,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _artwork(
                                context,
                                displayed,
                                cover,
                                artSize: shownArtSize,
                                compact: compact,
                              ),
                              SizedBox(height: compact ? 12 : 16),
                              _titleRow(context, displayed, app, player),
                              if (player.lyrics.isNotEmpty) ...[
                                SizedBox(height: compact ? 4 : 6),
                                PlayerLyricPreview(
                                  player: player,
                                  compact: compact,
                                  onTap: () => _openLyricsPage(context),
                                ),
                              ],
                              SizedBox(height: compact ? 8 : 12),
                              _progress(
                                context,
                                player,
                                song,
                                remaining:
                                    MediaQuery.sizeOf(context).width < 560,
                              ),
                              SizedBox(height: compact ? 4 : 8),
                              _controls(context, player),
                              SizedBox(height: compact ? 8 : 12),
                              _bottomActions(context, player, app, song),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (player.loading)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: Colors.transparent,
              ),
            ),
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + _topBarHeight + 6,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _noticeText == null ? 0 : 1,
                duration: const Duration(milliseconds: 160),
                child: _noticeText == null
                    ? const SizedBox.shrink()
                    : Center(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHigh
                                .withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                            border: Border.all(color: context.subtleBorder),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.28),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          child: Text(
                            _noticeText!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: context.neutral(0.86),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Transient message for the player, drawn as a pill under the top bar.
  ///
  /// A bottom snackbar is the wrong tool on this page: the transport row sits
  /// in the middle of the screen (the column spreads its children), so any
  /// bottom-anchored bar lands on the play button. myMusic solves it with a
  /// floating notice above the buttons; a top pill keeps the same promise
  /// without pushing the layout around.
  void _notice(String message) {
    _noticeTimer?.cancel();
    setState(() => _noticeText = message);
    _noticeTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _noticeText = null);
    });
  }

  /// Artwork or lyrics, plus the swipe-to-skip gesture. Shared by the phone
  /// column and the two-pane desktop layout.
  Widget _artwork(
    BuildContext context,
    Song song,
    String cover, {
    required double artSize,
    required bool compact,
  }) {
    final player = context.watch<PlayerController>();
    return SwipeToSkip(
      onNext: () => player.next(),
      onPrevious: () => player.previous(),
      child: _showLyrics
          ? SizedBox(
              height: compact ? artSize * 0.9 : artSize,
              child: _lyricsView(context, player),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: GestureDetector(
                // Double-tap the cover to like it, the way myMusic does: on a
                // phone the heart at the edge of the title is a stretch away.
                onDoubleTap: () async {
                  final app = context.read<AppState>();
                  final adding = !app.isFavorite(song);
                  HapticFeedback.mediumImpact();
                  try {
                    await app.toggleFavorite(song);
                    if (!context.mounted) return;
                    _notice(adding ? '已加入「我喜欢」' : '已取消喜欢');
                  } catch (error) {
                    if (context.mounted) _notice('$error');
                  }
                },
                // Long-press the cover for a 2x burst, the way myMusic does:
                // yanking through a slow lyric read is easier than opening the
                // speed sheet. Releasing restores the user's own speed.
                onLongPressStart: (_) {
                  _speedBeforeHold = player.speed;
                  if (_speedBeforeHold == 2.0) return;
                  HapticFeedback.selectionClick();
                  player.setSpeed(2.0);
                  _notice('2 倍速播放，松手恢复');
                },
                onLongPressEnd: (_) {
                  final restore = _speedBeforeHold;
                  _speedBeforeHold = null;
                  if (restore != null) player.setSpeed(restore);
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IslandArtwork(
                      url: cover,
                      size: artSize,
                      seed: song.key.isEmpty ? song.name : song.key,
                      playing: player.playing,
                    ),
                    if (song.source == 'local' && song.extra['hasCover'] == '0')
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: _coverFixChip(context, song),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _topBar(
    BuildContext context,
    Song song,
    Song displayed,
    AppState app,
    PlayerController player,
  ) {
    final fallback = player.playInfo?.fallback == true;
    final sourceName = app.sourceName(displayed.source);
    final fallbackLabel = !fallback
        ? null
        : player.fallbackVersionDiffers
        ? '已自动切换到 $sourceName · 版本不同'
        : '已自动切换到 $sourceName';
    final fallbackDetail = player.fallbackVersionDiffers
        ? '已自动切换到 $sourceName：${displayed.artist} - ${displayed.name}'
        : '已自动切换到 $sourceName';
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            IconButton(
              tooltip: _desktopHint(context, '返回（Esc）'),
              onPressed: _close,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            ),
            // Keeping the source pill and fallback label in the flexible
            // middle slot stops long track names from running under the
            // header buttons; the full title stays in the tooltip.
            Expanded(
              child: Center(
                child: fallbackLabel == null
                    ? Tooltip(
                        message: '切换音源与音质',
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: (MediaQuery.sizeOf(context).width - 150)
                                .clamp(140.0, 360.0),
                          ),
                          child: InkWell(
                            onTap: () =>
                                showSourceQualitySheet(context, displayed),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHigh
                                    .withValues(alpha: 0.74),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                                border: Border.all(color: context.subtleBorder),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: SourceBadge(
                                      name: sourceName,
                                      dense: true,
                                    ),
                                  ),
                                  if (_qualityBadgeText(player, displayed)
                                      case final quality?) ...[
                                    Container(
                                      width: 1,
                                      height: 14,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                      ),
                                      color: context.subtleBorder,
                                    ),
                                    Flexible(
                                      child: Text(
                                        quality,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.1,
                                          color: AppColors.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.unfold_more_rounded,
                                    size: 13,
                                    color: context.neutral(0.38),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                    : Tooltip(
                        message: fallbackDetail,
                        child: Text(
                          fallbackLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
              ),
            ),
            if (widget.inShell) _queueButton(context, app, player),
            if (supportsFullscreen)
              IconButton(
                tooltip: _desktopHint(context, '全屏（F11）'),
                onPressed: () => toggleFullscreen(),
                icon: const Icon(Icons.fullscreen_rounded, size: 24),
              ),
            IconButton(
              tooltip: '更多操作',
              onPressed: () {
                if (player.errorText != null) {
                  _notice(player.errorText!);
                } else {
                  showSongActions(context, song);
                }
              },
              icon: Icon(
                player.errorText == null
                    ? Icons.more_horiz_rounded
                    : Icons.error_outline_rounded,
                size: 24,
                color: player.errorText == null ? null : Colors.redAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Toolbar entry for the shell's docked playlist. The queue itself lives in
  /// the shell, so this only toggles the dock that Ctrl+P and the transport
  /// bar use. Hidden when the page runs full-screen on narrow layouts.
  Widget _queueButton(
    BuildContext context,
    AppState app,
    PlayerController player,
  ) {
    if (!usesDesktopShell(context)) {
      return const SizedBox.shrink();
    }
    final open = app.playQueueOpen;
    final count = player.queue.length;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: open
            ? '收起播放列表${count > 0 ? ' · $count 首' : ''}'
            : '展开播放列表${count > 0 ? ' · $count 首' : ''}',
        child: TextButton.icon(
          onPressed: () => app.setPlayQueueOpen(!open),
          icon: Icon(
            open ? Icons.queue_music_rounded : Icons.queue_music_outlined,
            size: 22,
          ),
          label: const Text('播放列表'),
          style: TextButton.styleFrom(
            foregroundColor: open ? AppColors.accent : context.neutral(0.68),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
        ),
      ),
    );
  }

  Widget _titleRow(
    BuildContext context,
    Song song,
    AppState app,
    PlayerController player, {
    bool large = false,
  }) {
    final artists = splitArtistNames(song.displayArtist);
    final album = song.album.trim();
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (large) ...[
                Text(
                  '正在播放',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.6,
                    color: AppColors.accent,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                song.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: large ? 30 : 22,
                  fontWeight: large ? FontWeight.w700 : FontWeight.w800,
                  letterSpacing: large ? -0.6 : null,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (artists.isEmpty && album.isEmpty)
                          Text(
                            '未知歌手',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: context.neutral(0.52),
                            ),
                          ),
                        if (artists.isNotEmpty)
                          Flexible(
                            // One link per artist: providers join collaborators
                            // with `;`, `/` or `、`, and searching the whole
                            // string would miss the individual artists.
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (var i = 0; i < artists.length; i++) ...[
                                  if (i > 0)
                                    Text(
                                      ' / ',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: context.neutral(0.42),
                                      ),
                                    ),
                                  _metaLink(
                                    context,
                                    artists[i],
                                    () => _openArtist(context, artists[i]),
                                    tooltip: '查看歌手',
                                  ),
                                ],
                              ],
                            ),
                          ),
                        if (artists.isNotEmpty && album.isNotEmpty)
                          Text(
                            ' · ',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: context.neutral(0.42),
                            ),
                          ),
                        if (album.isNotEmpty)
                          Flexible(
                            child: _metaLink(
                              context,
                              album,
                              () => _searchFor(context, album, type: 'album'),
                              tooltip: '搜索专辑',
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (song.source == 'local' || app.isDownloaded(song)) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            song.source == 'local'
                                ? Icons.offline_pin_rounded
                                : Icons.download_done_rounded,
                            size: 11,
                            color: AppColors.accent,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            song.source == 'local' ? '本地' : '已下载',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (player.radioMode)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.radio_rounded,
                            size: 11,
                            color: AppColors.accent,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '无限电台',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (song.source == 'bilibili') ...[
                const SizedBox(height: 4),
                _bilibiliSource(context, song),
              ],
            ],
          ),
        ),
        IconButton(
          onPressed: () async {
            await app.toggleFavorite(song);
          },
          style: IconButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh
                .withValues(alpha: 0.72),
            minimumSize: const Size.square(40),
          ),
          icon: Icon(
            app.isFavorite(song)
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            size: 21,
            color: app.isFavorite(song)
                ? AppColors.accentAlt
                : context.neutral(0.7),
          ),
        ),
      ],
    );
  }

  void _openArtist(BuildContext context, String artist) {
    final name = artist.trim();
    if (name.isEmpty) return;
    openContentFromPlayer(
      context,
      inShell: widget.inShell,
      replace: true,
      builder: (_) => ArtistPage(name: name),
    );
  }

  /// Opens a standalone search page for the tapped artist or album.
  ///
  /// It replaces the player page rather than the whole stack, so pressing back
  /// from the results returns to the playlist/album/ranking page the player was
  /// opened from.
  void _searchFor(BuildContext context, String query, {String type = 'song'}) {
    if (query.trim().isEmpty) return;
    openContentFromPlayer(
      context,
      inShell: widget.inShell,
      replace: true,
      builder: (_) =>
          SearchPage(showBack: true, initialQuery: query, initialType: type),
    );
  }

  Widget _metaLink(
    BuildContext context,
    String text,
    VoidCallback onTap, {
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              color: context.neutral(0.52),
              decoration: TextDecoration.underline,
              decorationColor: context.neutral(0.24),
            ),
          ),
        ),
      ),
    );
  }

  /// Shows the Bilibili uploader and a way back to the source video. The name
  /// is the raw video title now; the link still helps when the user has edited
  /// the displayed metadata or when an older entry kept a cleaned title.
  Widget _bilibiliSource(BuildContext context, Song song) {
    final uploader = (song.extra['uploader'] ?? '').trim();
    final rawTitle = (song.extra['raw_title'] ?? '').trim();
    final bvid = (song.extra['bvid'] ?? '').trim();
    final videoUrl = song.link.trim().isNotEmpty
        ? song.link.trim()
        : bvid.isNotEmpty
        ? 'https://www.bilibili.com/video/$bvid'
        : '';
    final style = TextStyle(fontSize: 11.5, color: context.neutral(0.45));
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 2,
      children: [
        if (uploader.isNotEmpty) Text('UP 主：$uploader', style: style),
        if (rawTitle.isNotEmpty && rawTitle != song.displayName)
          InkWell(
            mouseCursor: SystemMouseCursors.click,
            onTap: () => _showBilibiliSource(context, rawTitle, videoUrl),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '原始标题',
                style: style.copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: context.neutral(0.24),
                ),
              ),
            ),
          ),
        if (videoUrl.isNotEmpty)
          InkWell(
            mouseCursor: SystemMouseCursors.click,
            onTap: () => _showBilibiliSource(
              context,
              rawTitle.isEmpty ? song.displayName : rawTitle,
              videoUrl,
            ),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '查看视频',
                style: style.copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: context.neutral(0.24),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _showBilibiliSource(
    BuildContext context,
    String rawTitle,
    String videoUrl,
  ) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('B 站原始信息'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('视频标题'),
            const SizedBox(height: 6),
            SelectableText(rawTitle),
            if (videoUrl.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('视频地址'),
              const SizedBox(height: 6),
              SelectableText(videoUrl),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
          if (videoUrl.isNotEmpty)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _openExternal(videoUrl);
              },
              child: const Text('打开视频'),
            ),
        ],
      ),
    );
  }

  Future<void> _openExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// [remaining] swaps the right-hand label from the total duration to
  /// "-2:25". On a phone that is the useful number: nobody plans a listen from
  /// "this track is 3:05", they check how much is left.
  Widget _progress(
    BuildContext context,
    PlayerController player,
    Song song, {
    bool remaining = false,
  }) {
    return StreamBuilder<Duration>(
      stream: player.player.positionStream,
      builder: (context, snapshot) {
        final duration = player.effectiveDuration;
        final total = duration.inMilliseconds.toDouble();
        final played =
            (_dragValue ?? snapshot.data?.inMilliseconds.toDouble() ?? 0).clamp(
              0.0,
              total <= 0 ? 0.0 : total,
            );
        final dragging = _dragValue != null;
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: dragging ? 5 : 4,
                inactiveTrackColor: context.neutral(0.16),
                activeTrackColor: AppColors.accent,
                // A bigger thumb while dragging is the only "handle" a phone
                // needs to know it has grabbed the track.
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: dragging ? 9 : 6,
                  elevation: dragging ? 3 : 0,
                ),
                overlayShape: RoundSliderOverlayShape(
                  overlayRadius: dragging ? 20 : 14,
                ),
                overlayColor: AppColors.accent.withValues(alpha: 0.16),
                thumbColor: Colors.white,
              ),
              child: Slider(
                value: total <= 0 ? 0 : played,
                max: total <= 0 ? 1 : total,
                onChanged: total <= 0
                    ? null
                    : (value) {
                        // Only the preview follows the finger; the seek lands on
                        // release, so dragging does not stutter the audio.
                        setState(() => _dragValue = value);
                      },
                onChangeEnd: total <= 0
                    ? null
                    : (value) {
                        player.seek(Duration(milliseconds: value.round()));
                        setState(() => _dragValue = null);
                      },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _fmt(Duration(milliseconds: played.round())),
                    style: TextStyle(
                      fontSize: dragging ? 13 : 11.5,
                      fontWeight: dragging ? FontWeight.w700 : FontWeight.w400,
                      color: dragging
                          ? AppColors.accent
                          : context.neutral(0.38),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Row(
                    children: [
                      if (player.preview) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFC857)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            '试听片段',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFFFC857),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        remaining
                            ? '-${_fmt(Duration(milliseconds: (total - played).round().clamp(0, total.toInt())))}'
                            : _fmt(duration),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.38),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _controls(BuildContext context, PlayerController player) {
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.shell;
    final playSize = wide ? 56.0 : 72.0;
    final skipSize = wide ? 26.0 : 38.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _playModeButton(context, player),
        IconButton(
          tooltip: _desktopHint(context, '上一首（Ctrl + ←）'),
          onPressed: () {
            HapticFeedback.lightImpact();
            player.previous();
          },
          icon: Icon(Icons.skip_previous_rounded, size: skipSize),
        ),
        Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: context.accentGradient,
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark
                      ? 0.38
                      : 0.30,
                ),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              mouseCursor: SystemMouseCursors.click,
              customBorder: const CircleBorder(),
              onTap: () => player.toggle(),
              child: SizedBox(
                width: playSize,
                height: playSize,
                child: Center(
                  child: player.loading
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.onAccent,
                          ),
                        )
                      : AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(scale: animation, child: child),
                          child: Icon(
                            player.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey(player.playing),
                            size: wide ? 30 : 40,
                            color: AppColors.onAccent,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: _desktopHint(context, '下一首（Ctrl + →）'),
          onPressed: () {
            HapticFeedback.lightImpact();
            player.next();
          },
          icon: Icon(Icons.skip_next_rounded, size: skipSize),
        ),
        if (MediaQuery.sizeOf(context).width < AppBreakpoints.desktop)
          IconButton(
            tooltip: '播放列表',
            onPressed: () => _showQueue(context),
            icon: Icon(
              Icons.queue_music_rounded,
              size: 24,
              color: context.neutral(0.55),
            ),
          ),
      ],
    );
  }

  /// One button for the four mutually exclusive playback modes. The old layout
  /// had shuffle and repeat at opposite ends, which let both look active at
  /// the same time even though they answer the same question.
  Widget _playModeButton(BuildContext context, PlayerController player) {
    final mode = player.playMode;
    final active = mode != PlaybackMode.sequential;
    final icon = switch (mode) {
      PlaybackMode.shuffle => Icons.shuffle_rounded,
      PlaybackMode.repeatOne => Icons.repeat_one_rounded,
      _ => Icons.repeat_rounded,
    };
    return IconButton(
      tooltip: _playModeLabel(mode),
      onPressed: () {
        HapticFeedback.selectionClick();
        player.cyclePlayMode();
        _notice(_playModeLabel(player.playMode));
      },
      icon: Icon(
        icon,
        size: 22,
        color: active ? AppColors.accent : context.neutral(0.55),
      ),
    );
  }

  String _playModeLabel(PlaybackMode mode) => switch (mode) {
    PlaybackMode.sequential => '顺序播放',
    PlaybackMode.repeatAll => '列表循环',
    PlaybackMode.repeatOne => '单曲循环',
    PlaybackMode.shuffle => '随机播放',
  };

  void _toggleLyrics() {
    setState(() => _showLyrics = !_showLyrics);
  }

  void _showQueue(BuildContext context) {
    final player = context.read<PlayerController>();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _QueueSheet(player: player, pageContext: context),
    );
  }

  String _fmt(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
