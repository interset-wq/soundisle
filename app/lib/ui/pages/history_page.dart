import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_tile.dart';

/// Listening history and statistics.
///
/// Both halves read the same core sidecar: `/api/v1/history` for the timeline and
/// `/api/v1/stats` for play counts. The data was always there (the core records a
/// play on every track change), only the view was missing.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  /// 0 = 最近播放, 1 = 统计
  int _tab = 0;
  bool _loading = true;
  String? _error;
  List<PlayHistoryEntry> _entries = const [];
  PlaybackStats _stats = const PlaybackStats();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<ApiClient>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await api.history(limit: 200);
      final stats = await api.playbackStats();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _stats = stats;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  /// Distinct songs in play order, so one tap can queue what this page shows.
  List<Song> get _queue {
    final seen = <String>{};
    final songs = <Song>[];
    for (final entry in _entries) {
      if (seen.add(entry.song.key)) songs.add(entry.song);
    }
    return songs;
  }

  /// 最常听 ranked songs that still carry a full song object; entries recorded
  /// before the field existed cannot be queued and are skipped.
  List<Song> get _topSongs {
    final songs = <Song>[];
    for (final stat in _stats.top) {
      final song = stat.song;
      if (song != null) songs.add(song);
    }
    return songs;
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _loading
        ? '正在读取播放记录'
        : '${_stats.totalPlays} 次播放 · ${_stats.uniqueSongs} 首曲目';
    final queue = _tab == 0 ? _queue : _topSongs;

    return PageScaffold(
      title: '收听记录',
      subtitle: subtitle,
      scrollHeader: true,
      actions: [
        if (!_loading && queue.isNotEmpty)
          HeadAction(
            icon: Icons.play_circle_fill_rounded,
            tooltip: '播放全部',
            onTap: () => playSongList(context, queue, 0),
          ),
        HeadAction(icon: Icons.refresh_rounded, tooltip: '刷新', onTap: _load),
      ],
      toolbar: Row(
        children: [
          PagePill(
            label: '最近播放',
            selected: _tab == 0,
            count: _entries.isEmpty ? null : _entries.length,
            onTap: () => setState(() => _tab = 0),
          ),
          const SizedBox(width: 8),
          PagePill(
            label: '统计',
            selected: _tab == 1,
            onTap: () => setState(() => _tab = 1),
          ),
        ],
      ),
      child: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const LoadingList(count: 8);
    if (_error != null) {
      return EmptyState(
        icon: Icons.history_toggle_off_rounded,
        title: '读不到播放记录',
        subtitle: '$_error\n播放记录由本地核心保存，稍后再试一次。',
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    if (_entries.isEmpty) {
      return const EmptyState(
        icon: Icons.play_circle_outline_rounded,
        title: '还没有播放记录',
        subtitle: '开始听歌后，这里会按时间列出你听过的每一首。',
      );
    }
    final currentKey = context.watch<PlayerController>().current?.key;
    return _tab == 0 ? _timeline(context, currentKey) : _statistics(context);
  }

  // ---------------------------------------------------------------- timeline

  Widget _timeline(BuildContext context, String? currentKey) {
    final queue = _queue;
    final rows = <Widget>[];
    String? lastLabel;
    for (final entry in _entries) {
      final label = _dayLabel(entry.playedAt);
      if (label != lastLabel) {
        rows.add(_DayHeader(label: label));
        lastLabel = label;
      }
      rows.add(
        _HistoryRow(
          entry: entry,
          playing: currentKey == entry.song.key,
          onTap: () {
            final index = queue.indexWhere(
              (song) => song.key == entry.song.key,
            );
            playSongList(context, queue, index < 0 ? 0 : index);
          },
          onMore: () => showSongActions(context, entry.song),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
  }

  String _dayLabel(DateTime time) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return '今天';
    if (days == 1) return '昨天';
    if (days < 7) return '本周';
    if (days < 30) return '本月';
    return '${time.year} 年 ${time.month} 月';
  }

  // -------------------------------------------------------------- statistics

  Widget _statistics(BuildContext context) {
    final top = _stats.top;
    final maxCount = top.isEmpty ? 1 : top.first.playCount;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: _StatCard(
                label: '累计播放',
                value: '${_stats.totalPlays}',
                unit: '次',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                label: '听过曲目',
                value: '${_stats.uniqueSongs}',
                unit: '首',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                label: '单曲最多',
                value: '${top.isEmpty ? 0 : top.first.playCount}',
                unit: '次',
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        if (top.isEmpty)
          const EmptyState(
            icon: Icons.insights_rounded,
            title: '还没有足够的统计',
            subtitle: '多听几首之后，这里会排出你最常听的曲目。',
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                const Text(
                  '最常播放',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(width: 9),
                Text(
                  '按累计播放次数排名',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.neutral(0.35),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < top.length; i++)
            _StatRow(
              rank: i + 1,
              stat: top[i],
              fraction: top[i].playCount / maxCount,
              onTap: () {
                final songs = _topSongs;
                if (songs.isEmpty) return;
                playSongList(context, songs, i.clamp(0, songs.length - 1));
              },
            ),
        ],
        const SizedBox(height: 18),
        Text(
          '播放记录由本地核心维护，最多保留最近 1000 次播放，不上传任何服务器。',
          style: TextStyle(
            fontSize: 11,
            height: 1.6,
            color: context.neutral(0.3),
          ),
        ),
      ],
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: context.neutral(0.55),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Container(height: 1, color: context.neutral(0.05))),
        ],
      ),
    );
  }
}

/// One 46px play: cover, song, artist, then the clock time it started.
class _HistoryRow extends StatefulWidget {
  const _HistoryRow({
    required this.entry,
    required this.playing,
    required this.onTap,
    required this.onMore,
  });

  final PlayHistoryEntry entry;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final song = widget.entry.song;
    final time = widget.entry.playedAt;
    final clock =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    final app = context.read<AppState>();

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: _hover ? context.neutral(0.03) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const SizedBox(width: 2),
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 30,
                radius: 5,
                seed: song.displayName,
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        song.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: widget.playing ? AppColors.accent : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Text(
                  song.displayArtist.isEmpty ? '未知艺术家' : song.displayArtist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
                ),
              ),
              if (song.album.isNotEmpty)
                Expanded(
                  flex: 3,
                  child: Text(
                    song.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.neutral(0.34),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              SizedBox(
                width: 46,
                child: Text(
                  clock,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: context.neutral(0.36),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 40,
                child: _hover || isMobilePlatform(context)
                    ? InkResponse(
                        radius: 20,
                        onTap: widget.onMore,
                        child: Icon(
                          Icons.more_horiz_rounded,
                          size: 17,
                          color: context.neutral(0.55),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: context.neutral(0.42)),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 3),
              Text(
                unit,
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A ranked row with a proportional bar behind it.
class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.rank,
    required this.stat,
    required this.fraction,
    this.onTap,
  });

  final int rank;
  final HistoryStat stat;
  final double fraction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      margin: const EdgeInsets.only(bottom: 2),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          children: [
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: fraction.clamp(0.02, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      '$rank',
                      style: TextStyle(
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: rank <= 3
                            ? AppColors.accent
                            : context.neutral(0.32),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      stat.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      stat.artist.isEmpty ? '未知艺术家' : stat.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ),
                  Text(
                    '${stat.playCount} 次',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: context.neutral(0.55),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
