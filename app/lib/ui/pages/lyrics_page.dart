import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/lyric_word_text.dart';
import '../widgets/song_tile.dart' show showSongActions;

/// Full-screen lyrics, opened from the player's lyric preview or action.
///
/// The stage keeps the cover and song identity visible in a compact top bar,
/// gives most of the height to the lyrics, and floats the transport in a glass
/// deck at the bottom. The active line grows and fills word by word in the
/// accent colour; tap-to-seek, long-press copy, pinch type size and the lyric
/// offset tuner all work without leaving the reading surface.
class LyricsPage extends StatefulWidget {
  const LyricsPage({super.key});

  @override
  State<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends State<LyricsPage> {
  final ScrollController _controller = ScrollController();
  double _fontSize = 26;
  int _lastIndex = -2;
  bool _dragging = false;
  double? _scaleBase;
  double? _sizeHint;
  Timer? _sizeHintTimer;

  double get _lineExtent => _fontSize * 3.05;

  @override
  void dispose() {
    _sizeHintTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _showSize(double value) {
    _sizeHintTimer?.cancel();
    _sizeHintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _sizeHint = null);
    });
    setState(() {
      _fontSize = value;
      _sizeHint = value;
    });
  }

  void _scrollTo(int index) {
    if (!_controller.hasClients) return;
    final target = (index * _lineExtent).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final app = context.watch<AppState>();
    final song = player.current;
    if (song == null) {
      return Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.maybePop(context),
            child: const Text('回到播放页'),
          ),
        ),
      );
    }
    final cover = app.api.coverUrl(song.cover, source: song.source);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          _backdrop(cover, dark),
          SafeArea(
            child: Column(
              children: [
                _topBar(context, song, app, player, cover),
                Expanded(child: _lyricBody(context, player)),
                _transport(context, player, app, song),
              ],
            ),
          ),
          if (_sizeHint != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 132,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh
                          .withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(color: context.subtleBorder),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Text(
                      '歌词字号 ${_sizeHint!.round()}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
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

  /// A blurred, dimmed copy of the cover with two soft accent glows. Static
  /// (not animated) so a long reading session costs nothing after first paint.
  Widget _backdrop(String cover, bool dark) {
    final scheme = Theme.of(context).colorScheme;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty)
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 46, sigmaY: 46),
              child: CachedNetworkImage(
                imageUrl: cover,
                fit: BoxFit.cover,
                memCacheWidth: 256,
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.82, -0.62),
                radius: 1.15,
                colors: [
                  AppColors.accent.withValues(alpha: dark ? 0.22 : 0.14),
                  AppColors.accent.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.95, 0.55),
                radius: 1.05,
                colors: [
                  AppColors.accentAlt.withValues(alpha: dark ? 0.15 : 0.10),
                  AppColors.accentAlt.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  bg.withValues(alpha: dark ? 0.62 : 0.72),
                  bg.withValues(alpha: dark ? 0.78 : 0.84),
                  bg.withValues(alpha: dark ? 0.95 : 0.97),
                ],
                stops: const [0, 0.46, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.surface.withValues(alpha: 0),
                  scheme.surface.withValues(alpha: dark ? 0.08 : 0.18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(
    BuildContext context,
    Song song,
    AppState app,
    PlayerController player,
    String cover,
  ) {
    final accent = AppColors.accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 6, 4),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            IconButton(
              tooltip: '返回播放页',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 2),
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh
                    .withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.subtleBorder),
              ),
              child: CoverArt(
                url: cover,
                size: 36,
                radius: 9,
                seed: song.displayName,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${song.displayArtist} · ${app.sourceName(song.source)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.44),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: '歌词校正',
              onPressed: () => _showOffsetSheet(context, player),
              icon: Badge(
                isLabelVisible: player.lyricOffset != 0,
                label: Text('${player.lyricOffset.toStringAsFixed(1)}s'),
                backgroundColor: accent,
                textColor: AppColors.onAccent,
                textStyle: const TextStyle(fontSize: 9),
                child: Icon(Icons.tune_rounded, size: 20),
              ),
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              tooltip: '更多操作',
              onPressed: () => showSongActions(context, song),
              icon: const Icon(Icons.more_horiz_rounded, size: 22),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  /// Nudges the lyric timeline. Phone lyrics had no way to fix a track whose
  /// tags are half a second off, even though the desktop pane has had a stepper
  /// for a while; both write the same persisted [PlayerController.lyricOffset],
  /// so a correction made here also applies on the desktop player.
  Future<void> _showOffsetSheet(BuildContext context, PlayerController player) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final wide = MediaQuery.sizeOf(sheetContext).width >= 560;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, wide ? 20 : 8),
          child: ListenableBuilder(
            listenable: player,
            builder: (context, _) {
              final offset = player.lyricOffset;
              final label = offset == 0
                  ? '未校正'
                  : '${offset > 0 ? '+' : ''}${offset.toStringAsFixed(1)}s';
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '歌词校正',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '歌词比人声快了就调正数，慢了就调负数。设置对所有歌曲生效。',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: context.neutral(0.45),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _OffsetButton(
                          label: '−0.5s',
                          onTap: offset <= -5
                              ? null
                              : () => player.setLyricOffset(offset - 0.5),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _OffsetButton(
                          label: '复位',
                          selected: offset == 0,
                          onTap: offset == 0
                              ? null
                              : () => player.setLyricOffset(0),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _OffsetButton(
                          label: '+0.5s',
                          onTap: offset >= 5
                              ? null
                              : () => player.setLyricOffset(offset + 0.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: offset == 0
                            ? context.neutral(0.35)
                            : AppColors.accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.maybePop(sheetContext),
                      child: const Text('完成'),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _lyricBody(BuildContext context, PlayerController player) {
    final lyrics = player.lyrics;
    // Some providers (migu among them) hand back an untimed block of text.
    // There is nothing to highlight, but showing the words beats a dead
    // "格式无法识别" panel.
    final plain = lyrics.isEmpty
        ? _plainLines(player.rawLyric)
        : const <String>[];
    if (plain.isNotEmpty) return _plainLyrics(context, plain);
    if (lyrics.isEmpty) {
      final accent = AppColors.accent;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 70,
              height: 70,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: 0.09),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(
                player.lyricsLoading
                    ? Icons.hourglass_top_rounded
                    : Icons.lyrics_outlined,
                size: 28,
                color: accent.withValues(alpha: 0.68),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              player.lyricsLoading
                  ? '正在加载歌词…'
                  : (player.rawLyric.isEmpty ? '暂无歌词' : '歌词格式无法识别'),
              style: TextStyle(
                color: context.neutral(0.58),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (!player.lyricsLoading) ...[
              const SizedBox(height: 5),
              Text(
                '可在更多操作里切换音源或在线补全歌词',
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.36)),
              ),
            ],
          ],
        ),
      );
    }

    final accent = AppColors.accent;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final activeColor = Color.lerp(onSurface, accent, 0.60)!;
    final wordDim = context.neutral(0.28);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = ((constraints.maxHeight - _lineExtent) / 2).clamp(
          0.0,
          double.infinity,
        );
        return GestureDetector(
          // Pinch changes the type size only; the list keeps handling taps and
          // vertical drags itself. Base size is captured at gesture start so
          // cumulative scale events do not compound into a jump.
          onScaleStart: (_) => _scaleBase = _fontSize,
          onScaleUpdate: (details) {
            if (details.pointerCount < 2) return;
            final base = _scaleBase ?? _fontSize;
            final next = (base * details.scale).clamp(16.0, 30.0);
            if ((next - _fontSize).abs() < 0.2) return;
            _showSize(next);
          },
          onScaleEnd: (_) => _scaleBase = null,
          child: StreamBuilder<Duration>(
            stream: player.player.positionStream,
            builder: (context, snapshot) {
              final index = player.currentLyricIndex;
              final position = player.applyLyricOffset(
                snapshot.data ?? player.position,
              );
              if (index != _lastIndex && index >= 0 && !_dragging) {
                _lastIndex = index;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _scrollTo(index);
                });
              }
              return NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollStartNotification &&
                      notification.dragDetails != null) {
                    _dragging = true;
                  } else if (notification is ScrollEndNotification) {
                    _dragging = false;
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
                    stops: [0, 0.15, 0.82, 1],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: ListView.builder(
                    controller: _controller,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.symmetric(vertical: pad),
                    itemExtent: _lineExtent,
                    itemCount: lyrics.length,
                    itemBuilder: (context, i) {
                      final active = i == index;
                      final distance = index >= 0 ? (i - index).abs() : 99;
                      final near = distance == 1;
                      final opacity = distance == 1
                          ? 0.58
                          : distance == 2
                          ? 0.40
                          : distance == 3
                          ? 0.28
                          : 0.20;
                      final karaoke =
                          active &&
                          i < player.wordLyrics.length &&
                          player.wordLyrics[i].hasWordTiming;
                      final lineStyle = TextStyle(
                        fontSize: active
                            ? _fontSize
                            : _fontSize * (near ? 0.84 : 0.78),
                        height: active ? 1.32 : 1.36,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        letterSpacing: active ? -0.3 : 0,
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          player.seek(lyrics[i].time);
                        },
                        onLongPress: () async {
                          if (lyrics[i].text.trim().isEmpty) return;
                          await Clipboard.setData(
                            ClipboardData(text: lyrics[i].text),
                          );
                          if (context.mounted) {
                            showAppSnack(context, '已复制这句歌词');
                          }
                        },
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: karaoke
                                ? LyricWordText(
                                    line: player.wordLyrics[i],
                                    position: position,
                                    style: lineStyle,
                                    dimColor: wordDim,
                                    activeColor: activeColor,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                  )
                                : AnimatedDefaultTextStyle(
                                    duration: AppMotion.resolve(
                                      context,
                                      const Duration(milliseconds: 200),
                                    ),
                                    curve: Curves.easeOut,
                                    textAlign: TextAlign.center,
                                    style: lineStyle.copyWith(
                                      color: active
                                          ? activeColor
                                          : context.neutral(opacity),
                                    ),
                                    child: Text(
                                      lyrics[i].text.isEmpty
                                          ? '· · ·'
                                          : lyrics[i].text,
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// Lines from an untimed lyric: drop provider banners and the
  /// "title - artist / 词：… / 曲：…" header block, keep the rest.
  List<String> _plainLines(String raw) {
    if (raw.trim().isEmpty) return const [];
    final lines = <String>[];
    var inHeader = true;
    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('@')) continue;
      if (inHeader) {
        final isCredit = RegExp(
          r'^(词|曲|编曲|制作人|作词|作曲|监制|混音|母带|录音|和声|吉他|贝斯|鼓|弦乐|OP|SP|出品)',
        ).hasMatch(line);
        final isTitle = lines.isEmpty && line.contains(' - ');
        if (isCredit || isTitle || line.length <= 2) continue;
        inHeader = false;
      }
      lines.add(line);
    }
    return lines;
  }

  Widget _plainLyrics(BuildContext context, List<String> lines) {
    return ListView.builder(
      // Extra bottom room: the transport row sits right under the list and
      // the shader mask fades the tail, so a tight padding clipped the last line.
      padding: const EdgeInsets.fromLTRB(28, 28, 28, 56),
      physics: const BouncingScrollPhysics(),
      itemCount: lines.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Text(
              '歌词没有时间轴，无法跟随播放高亮',
              style: TextStyle(fontSize: 11, color: context.neutral(0.3)),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: GestureDetector(
            onLongPress: () async {
              await Clipboard.setData(ClipboardData(text: lines[i - 1]));
              if (context.mounted) showAppSnack(context, '已复制这句歌词');
            },
            child: Text(
              lines[i - 1],
              style: TextStyle(
                fontSize: _fontSize * 0.8,
                height: 1.45,
                color: context.neutral(0.72),
              ),
            ),
          ),
        );
      },
    );
  }

  String _clock(Duration value) {
    final seconds = value.isNegative ? 0 : value.inSeconds;
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    if (minutes < 60) return '$minutes:$rest';
    final hours = minutes ~/ 60;
    return '$hours:${(minutes % 60).toString().padLeft(2, '0')}:$rest';
  }

  IconData _modeIcon(PlaybackMode mode) => switch (mode) {
    PlaybackMode.sequential => Icons.playlist_play_rounded,
    PlaybackMode.repeatAll => Icons.repeat_rounded,
    PlaybackMode.repeatOne => Icons.repeat_one_rounded,
    PlaybackMode.shuffle => Icons.shuffle_rounded,
  };

  String _modeLabel(PlaybackMode mode) => switch (mode) {
    PlaybackMode.sequential => '顺序播放',
    PlaybackMode.repeatAll => '列表循环',
    PlaybackMode.repeatOne => '单曲循环',
    PlaybackMode.shuffle => '随机播放',
  };

  Widget _transport(
    BuildContext context,
    PlayerController player,
    AppState app,
    Song song,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final favorite = app.isFavorite(song);
    final mode = player.playMode;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 7),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer.withValues(alpha: dark ? 0.78 : 0.88),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: context.subtleBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.30 : 0.10),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: StreamBuilder<Duration>(
          stream: player.player.positionStream,
          builder: (context, snapshot) {
            final total = player.player.duration ?? Duration.zero;
            final elapsed = snapshot.data ?? Duration.zero;
            final totalMs = total.inMilliseconds;
            final doneMs = elapsed.inMilliseconds.clamp(
              0,
              totalMs <= 0 ? 1 : totalMs,
            );
            final fraction = totalMs <= 0 ? 0.0 : doneMs / totalMs;
            const timeStyle = TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      _clock(elapsed),
                      style: timeStyle.copyWith(color: context.neutral(0.46)),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: fraction,
                          minHeight: 3,
                          color: AppColors.accent,
                          backgroundColor: context.neutral(0.10),
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Text(
                      _clock(total),
                      style: timeStyle.copyWith(color: context.neutral(0.46)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    IconButton(
                      tooltip: favorite ? '取消喜欢' : '喜欢',
                      onPressed: () async {
                        HapticFeedback.selectionClick();
                        await app.toggleFavorite(song);
                      },
                      icon: Icon(
                        favorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 21,
                        color: favorite
                            ? AppColors.accentAlt
                            : context.neutral(0.52),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '上一首',
                      onPressed: player.previous,
                      icon: const Icon(Icons.skip_previous_rounded, size: 30),
                    ),
                    const SizedBox(width: 4),
                    _GlassPlayButton(
                      playing: player.playing,
                      onTap: player.toggle,
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '下一首',
                      onPressed: player.next,
                      icon: const Icon(Icons.skip_next_rounded, size: 30),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '播放模式：${_modeLabel(mode)}',
                      onPressed: player.cyclePlayMode,
                      icon: Icon(
                        _modeIcon(mode),
                        size: 21,
                        color: mode == PlaybackMode.sequential
                            ? context.neutral(0.52)
                            : AppColors.accent,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GlassPlayButton extends StatelessWidget {
  const _GlassPlayButton({required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.accent, AppColors.accentAlt],
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withValues(alpha: 0.34),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Icon(
            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 30,
            color: AppColors.onAccent,
          ),
        ),
      ),
    );
  }
}

/// One of the three lyric-offset steps: 38px tall, teal when it is the state
/// the user is already in.
class _OffsetButton extends StatelessWidget {
  const _OffsetButton({required this.label, this.onTap, this.selected = false});

  final String label;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return ClickCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.14)
                : context.neutral(0.05),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? AppColors.accent.withValues(alpha: 0.5)
                  : context.neutral(0.08),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: !enabled
                  ? context.neutral(0.28)
                  : (selected ? AppColors.accent : null),
            ),
          ),
        ),
      ),
    );
  }
}
