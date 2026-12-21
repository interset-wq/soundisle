import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../../core/word_lyric.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart' show showSongActions;

/// Full-screen lyrics, opened from the player's 歌词 action on a phone.
///
/// The player squeezes lyrics into the cover slot, which is fine as a preview
/// and unreadable while actually singing along. This page is the reading
/// surface: 24px active line with word-level highlight, tap-to-seek, long-press
/// to copy a line, pinch to change the type size, and a transport row at the
/// bottom so it is not a dead end.
class LyricsPage extends StatefulWidget {
  const LyricsPage({super.key});

  @override
  State<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends State<LyricsPage> {
  final ScrollController _controller = ScrollController();
  double _fontSize = 24;
  int _lastIndex = -2;
  bool _dragging = false;

  double get _lineExtent => _fontSize * 2.9;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
                _topBar(context, song, app, player),
                Expanded(child: _lyricBody(context, player)),
                _transport(context, player, app, song),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A blurred, dimmed copy of the cover. Static (not animated) so a long read
  /// costs nothing after the first frame.
  Widget _backdrop(String cover, bool dark) {
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty)
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
              child: Image.network(
                cover,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Theme.of(context).scaffoldBackgroundColor
                      .withValues(alpha: dark ? 0.86 : 0.88),
                  Theme.of(context).scaffoldBackgroundColor
                      .withValues(alpha: dark ? 0.94 : 0.96),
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
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: SizedBox(
        height: 44,
        child: Stack(
          children: [
            // 歌名/歌手居中显示，左右按钮浮在两侧，互不挤压。
            Positioned.fill(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${song.displayArtist} · ${app.sourceName(song.source)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                IconButton(
                  tooltip: '返回播放页',
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '歌词校正',
                  onPressed: () => _showOffsetSheet(context, player),
                  icon: Badge(
                    isLabelVisible: player.lyricOffset != 0,
                    label: Text('${player.lyricOffset.toStringAsFixed(1)}s'),
                    backgroundColor: AppColors.accent,
                    textColor: AppColors.onAccent,
                    textStyle: const TextStyle(fontSize: 9),
                    child: Icon(Icons.tune_rounded, size: 20),
                  ),
                ),
                IconButton(
                  tooltip: '更多操作',
                  onPressed: () => showSongActions(context, song),
                  icon: const Icon(Icons.more_horiz_rounded, size: 22),
                ),
              ],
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
              player.lyricsLoading
                  ? '正在加载歌词…'
                  : (player.rawLyric.isEmpty ? '暂无歌词' : '歌词格式无法识别'),
              style: TextStyle(color: context.neutral(0.45), fontSize: 13),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = ((constraints.maxHeight - _lineExtent) / 2).clamp(
          0.0,
          double.infinity,
        );
        return GestureDetector(
          // Pinch changes the type size only; the list keeps handling taps and
          // vertical drags itself.
          onScaleStart: (_) {},
          onScaleUpdate: (details) {
            if (details.pointerCount < 2) return;
            final next = (_fontSize * details.scale).clamp(12.0, 28.0);
            if ((next - _fontSize).abs() < 0.4) return;
            setState(() => _fontSize = next);
          },
          child: StreamBuilder<Duration>(
            stream: player.player.positionStream,
            builder: (context, snapshot) {
              final index = player.currentLyricIndex;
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
                    stops: [0, 0.14, 0.82, 1],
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
                      final karaoke =
                          active &&
                          i < player.wordLyrics.length &&
                          player.wordLyrics[i].hasWordTiming;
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
                                ? _karaoke(
                                    player.wordLyrics[i],
                                    player.applyLyricOffset(
                                      snapshot.data ?? Duration.zero,
                                    ),
                                  )
                                : AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 180),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: active
                                          ? _fontSize
                                          : _fontSize * 0.82,
                                      height: 1.3,
                                      fontWeight: active
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: active
                                          ? Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                          : context.neutral(0.24),
                                    ),
                                    child: Text(
                                      lyrics[i].text,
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

  Widget _karaoke(WordLyricLine line, Duration position) {
    return Text.rich(
      TextSpan(
        children: [
          for (final word in line.words)
            TextSpan(
              text: word.text,
              style: TextStyle(
                color: position >= word.start
                    ? Theme.of(context).colorScheme.onSurface
                    : context.neutral(0.24),
              ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: _fontSize,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _transport(
    BuildContext context,
    PlayerController player,
    AppState app,
    Song song,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: StreamBuilder<Duration>(
              stream: player.player.positionStream,
              builder: (context, snapshot) {
                final total = player.player.duration?.inMilliseconds ?? 0;
                final done = (snapshot.data?.inMilliseconds ?? 0).clamp(
                  0,
                  total == 0 ? 1 : total,
                );
                return LinearProgressIndicator(
                  value: total == 0 ? 0 : done / total,
                  minHeight: 2.5,
                  backgroundColor: context.neutral(0.08),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 38,
                radius: 8,
                seed: song.displayName,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      song.displayArtist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.4),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '上一首',
                onPressed: player.previous,
                icon: const Icon(Icons.skip_previous_rounded, size: 24),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: player.playing ? '暂停' : '播放',
                onPressed: player.toggle,
                icon: Icon(
                  player.playing
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_fill_rounded,
                  size: 38,
                ),
              ),
              IconButton(
                tooltip: '下一首',
                onPressed: player.next,
                icon: const Icon(Icons.skip_next_rounded, size: 24),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ],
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
