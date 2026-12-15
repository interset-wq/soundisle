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
import '../widgets/cover_art.dart';
import '../widgets/local_assets_sheet.dart';
import '../widgets/player_route.dart';
import '../widgets/song_tile.dart';
import 'lyrics_page.dart';
import '../widgets/source_quality_sheet.dart';
import '../widgets/swipe_to_skip.dart';
import 'downloads_page.dart';
import 'artist_page.dart';
import 'search_page.dart';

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

  /// Idle chrome, copied from myMusic's phone player: while playback runs and
  /// the user has not touched anything for a few seconds, the controls fade to
  /// a ghost so the cover and the lyric line own the screen. The first touch
  /// only wakes them, it never hits a button.
  Timer? _idleTimer;
  bool _chromeDim = false;
  bool _playingNow = false;
  bool _phoneLayout = false;

  /// Text of the transient pill under the top bar; see [_notice].
  String? _noticeText;
  Timer? _noticeTimer;

  static const _idleDelay = Duration(seconds: 4);

  /// Height of the row drawn by [_topBar], used to hang the notice pill just
  /// below it.
  static const double _topBarHeight = 52;

  bool get _canDim => _phoneLayout && _playingNow && _dragValue == null;

  void _armIdle() {
    _idleTimer?.cancel();
    if (!_canDim) return;
    _idleTimer = Timer(_idleDelay, () {
      if (!mounted || !_canDim) return;
      setState(() => _chromeDim = true);
    });
  }

  void _wakeChrome() {
    if (_chromeDim) setState(() => _chromeDim = false);
    _armIdle();
  }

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
    _idleTimer?.cancel();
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
    final artSize = (screen.shortestSide * 0.68).clamp(220.0, 380.0);
    _phoneLayout = screen.width < 560;
    _playingNow = player.playing;
    // Re-arm on every rebuild that changes the inputs; cheap and idempotent.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_canDim) {
        _idleTimer?.cancel();
        _idleTimer = null;
        if (_chromeDim) setState(() => _chromeDim = false);
      } else if (_idleTimer == null) {
        _armIdle();
      }
    });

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
            child: Listener(
              onPointerDown: (_) => _wakeChrome(),
              child: Column(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: kListMaxWidth),
                    child: _chrome(
                      _topBar(context, song, displayed, app, player),
                    ),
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
                                      constraints:
                                          const BoxConstraints(maxWidth: 520),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _artwork(
                                            context,
                                            displayed,
                                            cover,
                                            dark,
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
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _lyricsHeader(context, player),
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: _lyricsView(context, player),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      final compact = constraints.maxHeight < 560;
                      final topPadding = compact ? 4.0 : 10.0;
                      final available = constraints.maxHeight - topPadding - 12;
                      // Let the column fill the whole viewport and spread its
                      // sections out, so tall phones do not leave an empty band
                      // at the bottom. Short screens still scroll normally.
                      // Swipe-to-skip is limited to the artwork/lyrics: wrapping
                      // the whole page made the horizontal drag recognizer
                      // compete with the controls below and swallow their taps.
                      return SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(24, topPadding, 24, 12),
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
                                dark,
                                artSize: artSize,
                                compact: compact,
                              ),
                              SizedBox(height: compact ? 12 : 16),
                              _titleRow(context, displayed, app, player),
                              SizedBox(height: compact ? 8 : 12),
                              _chrome(
                                _progress(
                                  context,
                                  player,
                                  song,
                                  remaining:
                                      MediaQuery.sizeOf(context).width < 560,
                                ),
                              ),
                              SizedBox(height: compact ? 4 : 8),
                              _chrome(_controls(context, player)),
                              SizedBox(height: compact ? 8 : 12),
                              _chrome(
                                _bottomActions(context, player, app, song),
                              ),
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
                            color: Color.alphaBlend(
                              Colors.white.withValues(alpha: 0.06),
                              Theme.of(context).scaffoldBackgroundColor,
                            ),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: context.neutral(0.12)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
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

  /// Fades the transport chrome out while the phone player idles. The faded
  /// layer also stops taking taps, so the first touch anywhere on the screen
  /// only wakes the UI instead of hitting an invisible button.
  Widget _chrome(Widget child) {
    if (!_phoneLayout) return child;
    return AnimatedOpacity(
      opacity: _chromeDim ? 0.16 : 1,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      child: IgnorePointer(ignoring: _chromeDim, child: child),
    );
  }

  /// Artwork or lyrics, plus the swipe-to-skip gesture. Shared by the phone
  /// column and the two-pane desktop layout.
  Widget _artwork(
    BuildContext context,
    Song song,
    String cover,
    bool dark, {
    required double artSize,
    required bool compact,
  }) {
    final player = context.read<PlayerController>();
    return SwipeToSkip(
      onNext: () => player.next(),
      onPrevious: () => player.previous(),
      child: _showLyrics
          ? SizedBox(
              height:
                  compact ? artSize * 0.9 : artSize,
              child: _lyricsView(context, player),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 4,
              ),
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
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(
                                alpha: dark
                                    ? 0.38
                                    : 0.16,
                              ),
                          blurRadius: 34,
                          offset: const Offset(0, 16),
                        ),
                      ],
                    ),
                    child: CoverArt(
                      url: cover,
                      size: artSize,
                      radius: 26,
                      seed: song.name,
                    ),
                  ),
                  if (song.source == 'local' &&
                      song.extra['hasCover'] == '0')
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: _coverFixChip(
                        context,
                        song,
                      ),
                    ),
                ],
              )),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: _desktopHint(context, '返回（Esc）'),
            onPressed: _close,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          ),
          const SizedBox(width: 2),
          Tooltip(
            message: '切换音源与音质',
            child: InkWell(
              onTap: () => showSourceQualitySheet(context, displayed),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SourceBadge(name: app.sourceName(displayed.source)),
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
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: player.playInfo?.fallback == true
                  ? Text(
                      player.fallbackVersionDiffers
                          ? '已自动切换到 ${app.sourceName(displayed.source)}：'
                                '${displayed.artist} - ${displayed.name}'
                          : '已自动切换到 ${app.sourceName(displayed.source)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: const Color(0xFF54D68C).withValues(alpha: 0.9),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          if (widget.inShell) _queueButton(context, app, player),
          if (supportsFullscreen)
            IconButton(
              tooltip: '全屏（F11）',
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
    final artists = splitArtistNames(song.artist);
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
                song.name,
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
                            // with `;`, `/` or `、`, and opening the whole string
                            // as one artist would land on an empty page.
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
                                    () => _openArtist(
                                      context,
                                      song,
                                      artists[i],
                                    ),
                                    tooltip: '打开歌手页',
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
          icon: Icon(
            app.isFavorite(song)
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: app.isFavorite(song)
                ? AppColors.accentAlt
                : context.neutral(0.7),
          ),
        ),
      ],
    );
  }

  /// Opens the search tab for a tapped artist/album. The player route is
  /// Opens a standalone search page for the tapped artist or album.
  ///
  /// It replaces the player page rather than the whole stack, so pressing back
  /// from the results returns to the playlist/album/ranking page the player was
  /// opened from.
  void _searchFor(
    BuildContext context,
    String query, {
    String type = 'song',
  }) {
    if (query.trim().isEmpty) return;
    openContentFromPlayer(
      context,
      inShell: widget.inShell,
      replace: true,
      builder: (_) => SearchPage(
        showBack: true,
        initialQuery: query,
        initialType: type,
      ),
    );
  }

  /// Opens the artist page for the tapped name. NetEase serves the photo and
  /// bio; every other source degrades to a name-based aggregation in the core,
  /// so the current track's source is all the page needs.
  void _openArtist(BuildContext context, Song song, String artist) {
    final name = artist.trim();
    if (name.isEmpty) return;
    openContentFromPlayer(
      context,
      inShell: widget.inShell,
      replace: true,
      builder: (_) => ArtistPage(
        source: song.source,
        name: name,
      ),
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
        if (rawTitle.isNotEmpty && rawTitle != song.name)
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
              rawTitle.isEmpty ? song.name : rawTitle,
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
                        _wakeChrome();
                      },
                onChangeEnd: total <= 0
                    ? null
                    : (value) {
                        player.seek(Duration(milliseconds: value.round()));
                        setState(() => _dragValue = null);
                        _armIdle();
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
                      color: dragging ? AppColors.accent : context.neutral(0.38),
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
    final wide =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.shell;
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
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark
                      ? 0.34
                      : 0.26,
                ),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Material(
            color: context.invertedFill,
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
                            color: context.invertedInk,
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
                            color: context.invertedInk,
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

  Widget _bottomActions(
    BuildContext context,
    PlayerController player,
    AppState app,
    Song song, {
    bool allowLyricsToggle = true,
  }) {
    final isLocal = song.source == 'local';
    final downloaded = !isLocal && app.isDownloaded(song);
    final downloading = !isLocal && !downloaded && app.isDownloading(song);
    // Equal-width slots keep the row stable on narrow screens and when the
    // system font size is large.
    return Row(
      children: [
        if (allowLyricsToggle)
          Expanded(
            child: _action(
              context,
              icon: _showLyrics ? Icons.image_rounded : Icons.lyrics_rounded,
              label: _showLyrics ? '封面' : '歌词',
              // On a phone the cover slot is too narrow to read from, so 歌词
              // opens the dedicated page; desktop keeps the inline pane.
              onTap: () {
                if (MediaQuery.sizeOf(context).width < 560) {
                  Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LyricsPage(),
                    ),
                  );
                  return;
                }
                setState(() => _showLyrics = !_showLyrics);
              },
            ),
          ),
        Expanded(
          child: _action(
            context,
            icon: isLocal
                ? Icons.offline_pin_rounded
                : downloading
                ? Icons.downloading_rounded
                : downloaded
                ? Icons.download_done_rounded
                : Icons.download_rounded,
            label: isLocal
                ? '本地'
                : downloading
                ? '下载中'
                : (downloaded ? '已下载' : '下载'),
            active: isLocal || downloaded,
            onTap: () async {
              if (isLocal) {
                _notice('本地歌曲，无需下载');
                return;
              }
              if (downloaded) {
                _notice('已下载，可在音乐库 → 本地中播放');
                return;
              }
              if (downloading) {
                final messenger = ScaffoldMessenger.of(context);
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(
                  SnackBar(
                    content: const Text('正在下载'),
                    duration: const Duration(seconds: 3),
                    action: SnackBarAction(
                      label: '查看',
                      onPressed: () => openContentFromPlayer(
                        context,
                        inShell: widget.inShell,
                        builder: (_) => const DownloadsPage(),
                      ),
                    ),
                  ),
                );
                return;
              }
              try {
                final targets = await confirmBilibiliMetadata(context, [song]);
                if (targets == null) return;
                final result = await app.downloadSongs(targets);
                if (context.mounted) {
                  _notice(app.describeDownloadEnqueue(result));
                }
              } catch (error) {
                if (context.mounted) _notice('$error');
              }
            },
          ),
        ),
        Expanded(
          child: _action(
            context,
            icon: Icons.speed_rounded,
            label: _speedLabel(player.speed),
            onTap: () => _showSpeedSheet(context, player),
          ),
        ),
        Expanded(
          child: _action(
            context,
            icon: Icons.linear_scale_rounded,
            label: player.abActive
                ? 'A-B'
                : (player.abStart != null ? '设 B' : 'AB'),
            active: player.abStart != null,
            onTap: () => _showAbSheet(context, player),
          ),
        ),
        Expanded(
          child: _action(
            context,
            icon: Icons.bedtime_rounded,
            label: _sleepLabel(
              player.sleepRemaining,
              afterCurrent: player.sleepAfterCurrent,
            ),
            onTap: () => _showSleepSheet(context, player),
          ),
        ),
      ],
    );
  }

  String _speedLabel(double speed) {
    if (speed == 1.0) return '倍速';
    if (speed == speed.roundToDouble()) return '${speed.toInt()}x';
    return '${speed}x';
  }

  String _sleepLabel(Duration? remaining, {bool afterCurrent = false}) {
    if (afterCurrent) return '本曲后';
    if (remaining == null) return '定时';
    final minutes = (remaining.inSeconds / 60).ceil();
    return minutes <= 0 ? '定时' : '$minutes分';
  }

  /// A-B repeat: mark a start and an end, then loop between them while
  /// practising a part. Values are positions in the current track, so the sheet
  /// shows them as clock labels instead of raw numbers.
  void _showAbSheet(BuildContext context, PlayerController player) {
    final position = player.position;
    String clock(Duration value) {
      final minutes = value.inMinutes;
      final seconds = value.inSeconds % 60;
      return '$minutes:${seconds.toString().padLeft(2, '0')}';
    }

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  const Text(
                    'A-B 重复',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    player.abActive
                        ? '${clock(player.abStart!)} → ${clock(player.abEnd!)}'
                        : (player.abStart != null
                              ? '已设 A ${clock(player.abStart!)}，还差 B'
                              : '播到起点标 A，再播到终点标 B'),
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.42),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.flag_rounded, size: 20),
              title: const Text('设 A 为当前进度'),
              subtitle: Text(
                clock(position),
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () {
                player.markAbStart();
                Navigator.pop(sheetContext);
                _notice('已设 A：${clock(position)}');
              },
            ),
            ListTile(
              dense: true,
              enabled: player.abStart != null && position > player.abStart!,
              leading: const Icon(Icons.sports_score_rounded, size: 20),
              title: const Text('设 B 为当前进度'),
              subtitle: Text(
                player.abStart == null
                    ? '先设置 A'
                    : (position <= player.abStart!
                          ? '当前进度还没过 A'
                          : clock(position)),
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () {
                player.markAbEnd();
                Navigator.pop(sheetContext);
                if (player.abActive) _notice('A-B 重复已开启');
              },
            ),
            ListTile(
              dense: true,
              enabled: player.abStart != null,
              leading: const Icon(Icons.close_rounded, size: 20),
              title: const Text('清除 A-B'),
              onTap: () {
                player.clearAbRepeat();
                Navigator.pop(sheetContext);
                _notice('已清除 A-B');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showSpeedSheet(BuildContext context, PlayerController player) {
    const options = [0.75, 1.0, 1.25, 1.5, 2.0];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '播放速度',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            for (final value in options)
              ListTile(
                dense: true,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                title: Text(value == 1.0 ? '正常' : '$value x'),
                trailing: player.speed == value
                    ? Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: AppColors.accent,
                      )
                    : null,
                onTap: () {
                  player.setSpeed(value);
                  Navigator.pop(sheetContext);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showSleepSheet(BuildContext context, PlayerController player) {
    const options = <(String, Duration?)>[
      ('关闭定时', null),
      ('15 分钟', Duration(minutes: 15)),
      ('30 分钟', Duration(minutes: 30)),
      ('60 分钟', Duration(minutes: 60)),
    ];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  const Text(
                    '定时停止播放',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  if (player.sleepAfterCurrent)
                    Text(
                      '本曲结束后暂停',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.42),
                      ),
                    )
                  else if (player.sleepRemaining != null)
                    Text(
                      '剩余 ${_sleepLabel(player.sleepRemaining)}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.42),
                      ),
                    ),
                ],
              ),
            ),
            for (final option in options)
              ListTile(
                dense: true,
                title: Text(option.$1),
                onTap: () {
                  player.setSleepTimer(option.$2);
                  Navigator.pop(sheetContext);
                  _notice(
                    option.$2 == null ? '已取消定时停止' : '将在 ${option.$1}后暂停播放',
                  );
                },
              ),
            ListTile(
              dense: true,
              title: const Text('播完当前歌曲'),
              trailing: player.sleepAfterCurrent
                  ? Icon(
                      Icons.check_rounded,
                      size: 20,
                      color: AppColors.accent,
                    )
                  : null,
              onTap: () {
                final enable = !player.sleepAfterCurrent;
                player.setSleepAfterCurrent(enable);
                Navigator.pop(sheetContext);
                _notice(
                  enable ? '将在当前歌曲结束后暂停' : '已取消本曲结束后暂停',
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final color = active ? AppColors.accent : context.neutral(0.55);
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                color: active ? AppColors.accent : context.neutral(0.42),
                fontWeight: active ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverFixChip(BuildContext context, Song song) {
    return Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(8),
        onTap: () => showLocalAssetsSheet(context, song),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined, size: 16),
              SizedBox(width: 6),
              Text(
                '补封面',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Header above the desktop lyric pane: title plus a lyric offset stepper
  /// that shifts timestamps without editing the file.
  Widget _lyricsHeader(BuildContext context, PlayerController player) {
    final offset = player.lyricOffset;
    final label = offset == 0
        ? '同步'
        : '${offset > 0 ? '+' : ''}${offset.toStringAsFixed(1)}s';
    return Row(
      children: [
        Icon(Icons.lyrics_rounded, size: 18, color: AppColors.accent),
        const SizedBox(width: 8),
        const Text(
          '歌词',
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
        ),
        const Spacer(),
        if (player.lyrics.isNotEmpty) ...[
          IconButton(
            tooltip: '歌词延后 0.5 秒',
            visualDensity: VisualDensity.compact,
            onPressed: offset <= -5
                ? null
                : () => player.setLyricOffset(offset - 0.5),
            icon: Icon(
              Icons.remove_circle_outline_rounded,
              size: 18,
              color: context.neutral(0.55),
            ),
          ),
          Tooltip(
            message: '恢复默认同步',
            child: InkWell(
              mouseCursor: SystemMouseCursors.click,
              borderRadius: BorderRadius.circular(8),
              onTap: offset == 0 ? null : () => player.setLyricOffset(0),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: offset == 0
                        ? context.neutral(0.45)
                        : AppColors.accent,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '歌词提前 0.5 秒',
            visualDensity: VisualDensity.compact,
            onPressed: offset >= 5
                ? null
                : () => player.setLyricOffset(offset + 0.5),
            icon: Icon(
              Icons.add_circle_outline_rounded,
              size: 18,
              color: context.neutral(0.55),
            ),
          ),
        ],
      ],
    );
  }

  Widget _lyricsView(BuildContext context, PlayerController player) {
    if (player.lyricsLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (player.lyrics.isEmpty) {
      final song = player.current;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.neutral(0.05),
              ),
              child: Icon(
                Icons.lyrics_outlined,
                size: 28,
                color: context.neutral(0.3),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              player.rawLyric.isEmpty ? '暂无歌词' : '歌词格式无法识别',
              style: TextStyle(color: context.neutral(0.45), fontSize: 13),
            ),
            if (song != null && song.source == 'local') ...[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: () =>
                    showLocalAssetsSheet(context, song, lyricsOnly: true),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: const Text('在线补全歌词'),
              ),
            ],
          ],
        ),
      );
    }
    const lineExtent = 48.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Pad by half the viewport so the active line sits exactly in the
        // middle, and scroll by a constant extent per line.
        final pad = ((constraints.maxHeight - lineExtent) / 2).clamp(
          0.0,
          double.infinity,
        );
        return StreamBuilder<Duration>(
          stream: player.player.positionStream,
          builder: (context, snapshot) {
            final index = player.currentLyricIndex;
            if (index != _lastLyricIndex && index >= 0 && !_draggingLyrics) {
              _lastLyricIndex = index;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_lyricController.hasClients) return;
                final target = (index * lineExtent).clamp(
                  0.0,
                  _lyricController.position.maxScrollExtent,
                );
                _lyricController.animateTo(
                  target,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                );
              });
            }
            return NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _draggingLyrics = true;
                } else if (notification is ScrollEndNotification) {
                  _draggingLyrics = false;
                }
                return false;
              },
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0, 0.16, 0.84, 1],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: ListView.builder(
                  controller: _lyricController,
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.symmetric(vertical: pad),
                  itemExtent: lineExtent,
                  itemCount: player.lyrics.length,
                  itemBuilder: (context, i) {
                    final active = i == index;
                    final karaoke = active &&
                        i < player.wordLyrics.length &&
                        player.wordLyrics[i].hasWordTiming;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => player.seek(player.lyrics[i].time),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: karaoke
                              ? _karaokeLine(
                                  player.wordLyrics[i],
                                  player.applyLyricOffset(
                                    snapshot.data ?? Duration.zero,
                                  ),
                                  context,
                                )
                              : _lyricLineText(
                                  player, i, active, context,
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// A plain lyric line (no word-level timing), with an animated style on the
  /// active one.
  Widget _lyricLineText(
    PlayerController player,
    int i,
    bool active,
    BuildContext context,
  ) {
    return AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 200),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: active ? 16.5 : 13.5,
        height: 1.3,
        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        color: active
            ? Theme.of(context).colorScheme.onSurface
            : context.neutral(0.38),
      ),
      child: Text(
        player.lyrics[i].text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// The active line with word-level (karaoke) highlighting: words the
  /// playhead has already passed are drawn in full contrast, the rest stay
  /// dim. Rebuilt on every 200ms position tick.
  Widget _karaokeLine(
    WordLyricLine line,
    Duration position,
    BuildContext context,
  ) {
    return Text.rich(
      TextSpan(
        children: [
          for (final word in line.words)
            TextSpan(
              text: word.text,
              style: TextStyle(
                color: position >= word.start
                    ? Theme.of(context).colorScheme.onSurface
                    : context.neutral(0.38),
              ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 16.5,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
    );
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

/// Bottom sheet for the play queue.
///
/// Opens scrolled to the current song, the way a queue is expected to behave
/// once it is longer than the screen.
class _QueueSheet extends StatefulWidget {
  const _QueueSheet({required this.player, required this.pageContext});

  final PlayerController player;
  final BuildContext pageContext;

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  /// Height of one queue row: a two-line ListTile. Used only to estimate the
  /// first jump; the real row is revealed precisely afterwards.
  static const double _rowExtent = 72;
  static const Duration _revealDuration = Duration(milliseconds: 240);

  final GlobalKey _currentKey = GlobalKey();
  ScrollController? _scrollController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealCurrent(animate: false);
    });
  }

  /// Brings the now-playing row into view even when it is far down the queue.
  ///
  /// The list builds lazily, so the row may not exist yet: jump to an estimated
  /// offset first, then fine-tune once the real row has been laid out.
  void _revealCurrent({required bool animate}) {
    final controller = _scrollController;
    final index = widget.player.index;
    if (controller == null || !controller.hasClients || index < 0) return;

    final position = controller.position;
    final estimated =
        (index * _rowExtent - position.viewportDimension * 0.3).clamp(
      0.0,
      position.maxScrollExtent,
    );
    final current = _currentKey.currentContext;
    if (current != null) {
      Scrollable.ensureVisible(
        current,
        alignment: 0.3,
        duration: animate ? _revealDuration : Duration.zero,
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (animate) {
      controller.animateTo(
        estimated,
        duration: _revealDuration,
        curve: Curves.easeOutCubic,
      );
    } else {
      controller.jumpTo(estimated);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = _currentKey.currentContext;
      if (current == null) return;
      Scrollable.ensureVisible(
        current,
        alignment: 0.3,
        duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _fmtLong(Duration duration) {
    if (duration.inHours > 0) {
      final minutes = duration.inMinutes % 60;
      return '${duration.inHours} 小时${minutes == 0 ? '' : ' $minutes 分'}';
    }
    return '${duration.inMinutes} 分钟';
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      minChildSize: 0.35,
      builder: (context, scrollController) {
        _scrollController = scrollController;
        return ListenableBuilder(
          listenable: player,
          builder: (context, _) {
            final total = player.queue.fold<Duration>(
              Duration.zero,
              (sum, song) => sum + Duration(seconds: song.duration),
            );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '播放队列',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              player.queue.isEmpty
                                  ? '暂无歌曲'
                                  : '${player.queue.length} 首 · ${_fmtLong(total)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: context.neutral(0.42),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: player.radioMode
                            ? '关闭无限电台（列表播完暂停）'
                            : '无限电台（列表播完自动续播相似歌曲）',
                        onPressed: player.toggleRadioMode,
                        icon: Icon(
                          Icons.radio_rounded,
                          size: 21,
                          color: player.radioMode ? AppColors.accent : null,
                        ),
                      ),
                      IconButton(
                        tooltip: '保存队列为歌单',
                        onPressed: player.queue.isEmpty
                            ? null
                            : () {
                                final songs = List<Song>.of(player.queue);
                                Navigator.pop(context);
                                showAddToCollectionSongs(
                                  widget.pageContext,
                                  songs,
                                );
                              },
                        icon: const Icon(
                          Icons.playlist_add_rounded,
                          size: 21,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await player.stop();
                          if (!context.mounted) return;
                          // Close the queue sheet and the now-empty player
                          // page in one go.
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        },
                        icon: const Icon(
                          Icons.stop_circle_outlined,
                          size: 17,
                          color: Colors.redAccent,
                        ),
                        label: const Text(
                          '停止播放',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    scrollController: scrollController,
                    itemCount: player.queue.length,
                    onReorderItem: (oldIndex, newIndex) {
                      player.moveQueueItem(oldIndex, newIndex);
                    },
                    itemBuilder: (context, index) {
                      final song = player.queue[index];
                      final active = index == player.index;
                      return Padding(
                        key: active ? _currentKey : ValueKey('queue-$index'),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Material(
                          color: active
                              ? AppColors.accent.withValues(alpha: 0.10)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            leading: SizedBox(
                              width: 26,
                              child: Center(
                                child: active
                                    ? Icon(
                                        Icons.graphic_eq_rounded,
                                        color: AppColors.accent,
                                        size: 20,
                                      )
                                    : Text(
                                        '${index + 1}',
                                        style: TextStyle(
                                          color: context.neutral(0.32),
                                          fontSize: 12,
                                        ),
                                      ),
                              ),
                            ),
                            title: Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? AppColors.accent : null,
                              ),
                            ),
                            subtitle: Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.neutral(0.45),
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: '从队列移除',
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: context.neutral(0.35),
                              ),
                              onPressed: () => player.removeFromQueue(index),
                            ),
                            onTap: () => player.playSong(
                              song,
                              queue: player.queue,
                              startIndex: index,
                              shuffleRest: false,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
