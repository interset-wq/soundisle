import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/history_models.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_tile.dart';
import 'artist_page.dart';

part 'history_page.stats.dart';

/// Listening history and statistics.
///
/// Both halves read the same local core store: `/api/v1/history` for the
/// timeline (including listened seconds and completion) and `/api/v1/stats`
/// for listening time, completion and rankings. The data stays on device.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.initialTab = 0});

  /// 0 = recent plays, 1 = listening statistics.
  final int initialTab;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late int _tab = widget.initialTab == 1 ? 1 : 0;

  /// 0 = all retained history, 30 / 7 = recent local days.
  int _rangeDays = 0;
  bool _loading = true;
  bool _statsLoading = false;
  String? _error;
  String? _statsError;
  int _statsGeneration = 0;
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
      _statsError = null;
    });
    final generation = ++_statsGeneration;
    try {
      final entries = await api.history(limit: 200);
      final stats = await api.playbackStats(days: _rangeDays);
      if (!mounted || generation != _statsGeneration) return;
      setState(() {
        _entries = entries;
        _stats = stats;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _statsGeneration) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _reloadStats() async {
    final generation = ++_statsGeneration;
    setState(() {
      _statsLoading = true;
      _statsError = null;
    });
    try {
      final stats = await context.read<ApiClient>().playbackStats(
        days: _rangeDays,
      );
      if (!mounted || generation != _statsGeneration) return;
      setState(() {
        _stats = stats;
        _statsLoading = false;
      });
    } catch (error) {
      if (!mounted || generation != _statsGeneration) return;
      setState(() {
        _statsLoading = false;
        _statsError = '$error';
      });
    }
  }

  void _setRange(int days) {
    if (_rangeDays == days) return;
    setState(() => _rangeDays = days);
    _reloadStats();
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

  /// Most played songs that still carry a full song object; entries recorded
  /// before the field existed cannot be queued and are skipped.
  List<Song> get _topSongs {
    final songs = <Song>[];
    for (final stat in _stats.top) {
      final song = stat.song;
      if (song != null) songs.add(song);
    }
    return songs;
  }

  String get _subtitle {
    if (_loading) return '正在读取播放记录';
    final duration = _stats.totalListenedSeconds > 0
        ? ' · ${_fmtListenShort(_stats.totalListenedSeconds)}'
        : '';
    return '${_stats.totalPlays} 次播放 · ${_stats.uniqueSongs} 首曲目$duration';
  }

  @override
  Widget build(BuildContext context) {
    final queue = _tab == 0 ? _queue : _topSongs;

    return PageScaffold(
      title: '收听记录',
      subtitle: _subtitle,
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
            label: '听歌统计',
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
        subtitle: '开始听歌后，这里会按时间列出你听过的每一首，并统计收听时长与偏好。',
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

  void _openArtist(BuildContext context, String name) {
    final artist = name.trim();
    if (artist.isEmpty) return;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ArtistPage(name: artist)));
  }

  // -------------------------------------------------------------- statistics

  Widget _statistics(BuildContext context) {
    final stats = _stats;
    final top = stats.top;
    final maxCount = top.isEmpty ? 1 : top.first.playCount;
    final app = context.read<AppState>();
    final animatedStyle = AnimatedOpacity(
      opacity: _statsLoading ? 0.55 : 1,
      duration: const Duration(milliseconds: 160),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ListeningHero(stats: stats, rangeDays: _rangeDays),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  label: '播放次数',
                  value: '${stats.totalPlays}',
                  unit: '次',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatCard(
                  label: '听过曲目',
                  value: '${stats.uniqueSongs}',
                  unit: '首',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatCard(
                  label: '活跃天数',
                  value: '${stats.activeDays}',
                  unit: '天',
                ),
              ),
            ],
          ),
          if (stats.completedPlays + stats.skippedPlays > 0) ...[
            const SizedBox(height: 12),
            _CompletionCard(stats: stats),
          ],
          const SizedBox(height: 18),
          _WeeklyChart(daily: stats.daily),
          const SizedBox(height: 12),
          _RhythmCard(hourly: stats.hourly),
          if (stats.topArtists.isNotEmpty) ...[
            const SizedBox(height: 22),
            const _SectionLabel(title: '常听歌手', hint: '按播放次数排名'),
            const SizedBox(height: 8),
            for (var i = 0; i < stats.topArtists.length; i++)
              _ArtistRow(
                rank: i + 1,
                stat: stats.topArtists[i],
                fraction:
                    stats.topArtists[i].playCount /
                    stats.topArtists.first.playCount,
                onTap: () => _openArtist(context, stats.topArtists[i].name),
              ),
          ],
          if (stats.topAlbums.isNotEmpty) ...[
            const SizedBox(height: 22),
            const _SectionLabel(title: '常听专辑', hint: '按播放次数排名'),
            const SizedBox(height: 8),
            for (var i = 0; i < stats.topAlbums.length; i++)
              _AlbumRow(
                rank: i + 1,
                stat: stats.topAlbums[i],
                fraction:
                    stats.topAlbums[i].playCount /
                    stats.topAlbums.first.playCount,
              ),
          ],
          if (stats.topSources.isNotEmpty) ...[
            const SizedBox(height: 22),
            const _SectionLabel(title: '音源分布', hint: '按播放次数排序'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final source in stats.topSources)
                  _SourceStatChip(
                    name: app.sourceName(source.source),
                    stat: source,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          if (top.isEmpty)
            const EmptyState(
              icon: Icons.insights_rounded,
              title: '这个时间范围内没有播放',
              subtitle: '换一个范围，或再多听几首之后回来看看。',
            )
          else ...[
            const _SectionLabel(title: '最常播放', hint: '按播放次数排名'),
            const SizedBox(height: 8),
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
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in const [
                    (0, '全部'),
                    (30, '近 30 天'),
                    (7, '近 7 天'),
                  ])
                    PagePill(
                      label: entry.$2,
                      selected: _rangeDays == entry.$1,
                      onTap: () => _setRange(entry.$1),
                    ),
                ],
              ),
            ),
            if (_statsLoading)
              const Padding(
                padding: EdgeInsets.only(left: 10),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
        if (_statsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _InlineError(message: _statsError!, onRetry: _reloadStats),
          ),
        const SizedBox(height: 14),
        animatedStyle,
        const SizedBox(height: 18),
        Text(
          '收听时长按实际播放秒数累计；播放记录由本地核心维护，最多保留最近 1000 次播放，不上传任何服务器。',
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

// ---------------------------------------------------------------- timeline UI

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

/// One play: cover, song, artist/listening detail, then the clock time.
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
    final artist = song.displayArtist.isEmpty ? '未知艺术家' : song.displayArtist;
    final entry = widget.entry;
    final listenLabel = entry.completed
        ? '听完 ${_fmtClock(entry.listenedSeconds)}'
        : entry.skipped && entry.listenedSeconds <= 0
        ? '跳过'
        : entry.listenedSeconds > 0
        ? '听 ${_fmtClock(entry.listenedSeconds)}'
        : '';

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
                  listenLabel.isEmpty ? artist : '$artist · $listenLabel',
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
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: context.neutral(0.42)),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  unit,
                  style: TextStyle(fontSize: 11, color: context.neutral(0.42)),
                ),
              ],
            ),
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
    final detail = stat.listenedSeconds > 0
        ? '${stat.playCount} 次 · ${_fmtListenShort(stat.listenedSeconds)}'
        : '${stat.playCount} 次';
    return Container(
      height: 46,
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
                  const SizedBox(width: 8),
                  Text(
                    detail,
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
