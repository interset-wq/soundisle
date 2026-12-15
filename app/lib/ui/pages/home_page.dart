import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/daily_mix.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart';
import 'history_page.dart';
import 'toplists_page.dart';

/// Home is a chart page, not a store front: pick a source, read the featured
/// chart's top songs, browse the rest of that source's charts, then the hot
/// list. Local shortcuts (continue, daily mix, history) sit in one compact band
/// at the top so they stay one click away without pushing charts off screen.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.onOpenSearch,
    required this.onOpenLibrary,
  });

  final VoidCallback onOpenSearch;
  final VoidCallback onOpenLibrary;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// How many rows the featured chart shows before "完整榜单".
  static const _featuredRows = 6;

  String _source = '';
  List<TopList> _charts = const [];
  List<Song> _featured = const [];
  List<Song> _hot = const [];
  bool _loading = true;
  String? _error;
  DateTime? _updatedAt;
  /// Full song lists fetched for "播放全部" on charts other than the featured one.
  final Map<String, List<Song>> _chartSongs = {};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  /// Loads charts for [source]; an empty source asks the core for every source
  /// and keeps the first one that actually returned charts, so home works even
  /// before the source list has arrived.
  Future<void> _load({String? source}) async {
    final api = context.read<ApiClient>();
    final request = source ?? _source;
    setState(() {
      _loading = true;
      _error = null;
      if (source != null) {
        _source = source;
        _charts = const [];
        _featured = const [];
        _hot = const [];
      }
    });

    List<TopList> charts = const [];
    List<Song> featured = const [];
    List<Song> hot = const [];
    String? error;
    String resolved = request;

    try {
      final groups = await api.topLists(
        sources: request.isEmpty ? const [] : [request],
      );
      final group = groups.firstWhere(
        (g) => g.lists.isNotEmpty,
        orElse: () => const TopListGroup(source: '', name: ''),
      );
      charts = group.lists;
      resolved = request.isEmpty ? group.source : request;
      if (group.lists.isEmpty && group.error.isNotEmpty) error = group.error;
    } catch (e) {
      error = '$e';
    }

    final featuredChart = charts.isNotEmpty ? charts.first : null;
    await Future.wait<void>([
      if (featuredChart != null)
        () async {
          try {
            final songs = await api.toplistSongs(
              featuredChart.source.isEmpty ? resolved : featuredChart.source,
              featuredChart.id,
            );
            _chartSongs[_chartKey(featuredChart)] = songs;
            featured = songs.take(_featuredRows).toList();
          } catch (_) {}
        }(),
      () async {
        try {
          hot = await api.hotSongs(resolved, limit: 20);
        } catch (_) {}
      }(),
    ]);

    if (!mounted || resolved != _source && request.isNotEmpty) return;
    setState(() {
      _source = resolved;
      _charts = charts;
      _featured = featured;
      _hot = hot;
      _loading = false;
      _updatedAt = DateTime.now();
      if (charts.isEmpty && hot.isEmpty) {
        _error = error ?? '榜单没有加载出来，可能是网络问题或平台接口暂时不可用';
      }
    });
  }

  static String _chartKey(TopList chart) => '${chart.source}/${chart.id}';

  /// Charts return only a handful of rows on the page; playing a whole chart
  /// needs the full list, fetched once and cached.
  Future<void> _playChart(BuildContext context, TopList chart) async {
    final api = context.read<ApiClient>();
    var songs = _chartSongs[_chartKey(chart)];
    if (songs == null || songs.isEmpty) {
      try {
        songs = await api.toplistSongs(
          chart.source.isEmpty ? _source : chart.source,
          chart.id,
        );
        _chartSongs[_chartKey(chart)] = songs;
      } catch (_) {
        songs = const [];
      }
    }
    if (!context.mounted) return;
    if (songs.isEmpty) {
      showAppSnack(context, '《${chart.name}》没有取到歌曲');
      return;
    }
    await playSongList(context, songs, 0);
  }

  void _openChart(BuildContext context, TopList chart) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TopListSongsPage(topList: chart)),
    );
  }

  void _openAllCharts(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const TopListsPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < AppBreakpoints.desktop;
    final phone = width < 560;
    final horizontal = phone ? 16.0 : 24.0;
    final twoPane = !narrow && width >= 1040;

    final daily = buildDailyMix(
      favorites: app.favorites?.songs ?? const [],
      recent: app.recentSongs,
      filler: _hot,
    );
    final lastPlayed = app.recentSongs.isNotEmpty ? app.recentSongs.first : null;

    final chartSources = _chartSources(app);
    final featured = _charts.isNotEmpty ? _charts.first : null;
    final more = _charts.skip(1).toList();

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, phone ? 10 : 16, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _Greeting(
            greeting: _greeting(),
            detail: _greetingDetail(app, lastPlayed),
            compact: phone,
            onShuffle: () => _shufflePlay(context, app, player),
            onHistory: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistoryPage()),
            ),
            onRefresh: _loading ? null : () => _load(source: _source),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _NowStrip(player: player),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _ShortcutBand(
            stacked: phone,
            dailyCount: daily.length,
            onDaily: () => openPlaylist(
              context,
              Playlist(
                id: '',
                name: '每日推荐',
                creator: '每日自动混音',
                description: '根据你的喜欢与最近播放生成，每天 0 点更新',
                trackCount: daily.length,
              ),
              initialSongs: daily,
            ),
            historyDetail: app.recentSongs.isEmpty
                ? '听一首就会开始记录'
                : '${app.recentSongs.length} 首最近播放',
            onHistory: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistoryPage()),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 22, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _SourceChips(
            sources: chartSources,
            selected: _source,
            onSelect: (id) {
              if (id == _source) return;
              _load(source: id);
            },
          ),
        ),
      ),
      if (_loading && _charts.isEmpty)
        const SliverToBoxAdapter(
          child: SizedBox(height: 420, child: LoadingList(count: 6)),
        )
      else if (_charts.isEmpty && _hot.isEmpty)
        SliverToBoxAdapter(
          child: SizedBox(
            height: 320,
            child: EmptyState(
              icon: Icons.wifi_off_rounded,
              title: '榜单没有加载出来',
              subtitle: '${_error ?? '可能是网络问题'}\n换一个音源，或稍后再试。',
              action: FilledButton(onPressed: () => _load(), child: const Text('重试')),
            ),
          ),
        )
      else ...[
        if (featured != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 18, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: twoPane
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _featuredBlock(context, player, featured)),
                        const SizedBox(width: 26),
                        SizedBox(
                          width: 320,
                          child: _MoreCharts(
                            charts: more,
                            sourceName: app.sourceName(_source),
                            onOpen: (chart) => _openChart(context, chart),
                            columns: 2,
                            limit: 4,
                            onAll: () => _openAllCharts(context),
                          ),
                        ),
                      ],
                    )
                  : _featuredBlock(context, player, featured),
            ),
          ),
        if (!twoPane && more.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _MoreCharts(
                charts: more,
                sourceName: app.sourceName(_source),
                onOpen: (chart) => _openChart(context, chart),
                columns: phone ? 2 : 3,
                limit: phone ? 4 : 6,
                onAll: () => _openAllCharts(context),
              ),
            ),
          ),
        if (_hot.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _HotSection(
                songs: _hot,
                sourceName: app.sourceName(_source),
                twoColumn: !phone,
                player: player,
                onPlayAll: () => playSongList(context, _hot, 0),
              ),
            ),
          ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 32)),
    ];

    return ContentFrame(
      maxWidth: 1200,
      child: RefreshIndicator(
        onRefresh: () => _load(source: _source),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: slivers,
        ),
      ),
    );
  }

  /// Featured chart: full name + spotlight on #1 + a few rows, with the rest of
  /// the source's charts beside it on a wide window.
  Widget _featuredBlock(
    BuildContext context,
    PlayerController player,
    TopList chart,
  ) {
    final sourceName = context.read<AppState>().sourceName(
      chart.source.isEmpty ? _source : chart.source,
    );
    final meta = [
      sourceName,
      if (_updatedAt != null) '${_clock(_updatedAt!)} 读取',
      if (chart.updateFrequency.isNotEmpty) chart.updateFrequency,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: chart.name.isEmpty ? '主推榜单' : chart.name,
          subtitle: meta,
        ),
        if (_featured.isNotEmpty) ...[
          _ChartSpotlight(
            song: _featured.first,
            playing: player.current?.key == _featured.first.key,
            onPlay: () => _playChart(context, chart),
          ),
          for (var i = 1; i < _featured.length; i++)
            _RankRow(
              song: _featured[i],
              rank: i + 1,
              queue: _featured,
              index: i,
              selected: player.current?.key == _featured[i].key,
              playing: player.playing && player.current?.key == _featured[i].key,
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () => _playChart(context, chart),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('播放全部'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => _openChart(context, chart),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  side: BorderSide(color: context.subtleBorder),
                  foregroundColor: context.neutral(0.72),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('查看完整榜单'),
              ),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              '这个榜单暂时没有取到歌曲',
              style: TextStyle(fontSize: 12.5, color: context.neutral(0.4)),
            ),
          ),
      ],
    );
  }

  List<SourceInfo> _chartSources(AppState app) {
    // Follow the order the user set for search sources, then append the rest.
    final ordered = <SourceInfo>[];
    void add(SourceInfo? info) {
      if (info == null || !info.topList) return;
      if (ordered.any((e) => e.id == info.id)) return;
      ordered.add(info);
    }

    for (final id in app.defaultSources) {
      add(app.sourceInfo(id));
    }
    for (final info in app.sources) {
      add(info);
    }
    return ordered;
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 6) return '夜深了';
    if (hour < 12) return '早上好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  String _greetingDetail(AppState app, Song? lastPlayed) {
    final parts = <String>[];
    if (lastPlayed != null) {
      parts.add('上次听到《${lastPlayed.name}》· ${lastPlayed.artist}');
    }
    if (app.localSongs.isNotEmpty) {
      parts.add('${app.localSongs.length} 首本地歌曲');
    }
    if (parts.isEmpty) return '把本地音乐加进来，或者直接搜索';
    return parts.join(' · ');
  }

  Future<void> _shufflePlay(
    BuildContext context,
    AppState app,
    PlayerController player,
  ) async {
    final pool = app.localSongs.length >= 3 ? app.localSongs : app.recentSongs;
    if (pool.isEmpty) {
      widget.onOpenLibrary();
      return;
    }
    final shuffled = List<Song>.of(pool)..shuffle();
    if (!player.shuffle) player.toggleShuffle();
    await playSongList(context, shuffled, 0, openPlayer: false);
  }
}

String _clock(DateTime time) {
  final h = time.hour.toString().padLeft(2, '0');
  final m = time.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

class _Greeting extends StatelessWidget {
  const _Greeting({
    required this.greeting,
    required this.detail,
    required this.compact,
    required this.onShuffle,
    required this.onHistory,
    required this.onRefresh,
  });

  final String greeting;
  final String detail;
  final bool compact;
  final VoidCallback onShuffle;
  final VoidCallback onHistory;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final actionStyle = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      minimumSize: const Size(0, 32),
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 13),
      side: BorderSide(color: context.subtleBorder),
      foregroundColor: context.neutral(0.75),
      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greeting,
          style: TextStyle(
            fontSize: compact ? 23 : 27,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: context.neutral(0.45)),
        ),
      ],
    );
    final actions = <Widget>[
      OutlinedButton.icon(
        onPressed: onShuffle,
        icon: const Icon(Icons.shuffle_rounded, size: 15),
        label: Text(compact ? '随机' : '随机播放'),
        style: actionStyle,
      ),
      const SizedBox(width: 8),
      OutlinedButton.icon(
        onPressed: onHistory,
        icon: const Icon(Icons.history_rounded, size: 15),
        label: Text(compact ? '记录' : '收听记录'),
        style: actionStyle,
      ),
      const SizedBox(width: 4),
      IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: '刷新榜单',
        onPressed: onRefresh,
        icon: Icon(Icons.refresh_rounded, size: 19, color: context.neutral(0.55)),
      ),
    ];
    // Phones have no room for the buttons beside the greeting; the subtitle
    // would be truncated to "上次听到《…" otherwise.
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          const SizedBox(height: 8),
          Row(children: actions),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: title),
        const SizedBox(width: 10),
        ...actions,
      ],
    );
  }
}

/// Compact "what was I doing" strip: one row, 56px, with a hairline progress
/// bar. The mini player repeats this on mobile, so it collapses to nothing
/// there when a track is already playing.
class _NowStrip extends StatelessWidget {
  const _NowStrip({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final phone = MediaQuery.sizeOf(context).width < 560;
    final song = player.current ?? (app.recentSongs.isNotEmpty ? app.recentSongs.first : null);
    if (song == null) return const SizedBox.shrink();
    if (phone && player.current != null) return const SizedBox.shrink();

    final isCurrent = player.current?.key == song.key;
    final total = isCurrent ? player.effectiveDuration : Duration(milliseconds: song.duration);
    final isPlaying = isCurrent && player.playing;

    return ClickCursor(
      child: Material(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => app.setNowPlayingOpen(true),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 56,
            padding: const EdgeInsets.only(left: 8, right: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.subtleBorder),
            ),
            child: Row(
              children: [
                CoverArt(
                  url: app.api.coverUrl(song.cover, source: song.source),
                  size: 40,
                  radius: 8,
                  seed: song.name,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isCurrent ? song.name : '继续听《${song.name}》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.neutral(0.45),
                              ),
                            ),
                          ),
                          if (total.inSeconds > 0)
                            _Progress(
                              player: player,
                              active: isCurrent,
                              total: total,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: isPlaying ? '暂停' : '播放',
                  onPressed: isCurrent
                      ? () => player.toggle()
                      : () => playSongList(context, app.recentSongs, 0, openPlayer: false),
                  icon: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 24,
                    color: AppColors.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.player,
    required this.active,
    required this.total,
  });

  final PlayerController player;
  final bool active;
  final Duration total;

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    if (!active) {
      return Text(
        _fmt(total),
        style: TextStyle(
          fontSize: 11,
          color: context.neutral(0.35),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    }
    return StreamBuilder<Duration>(
      stream: player.player.positionStream,
      builder: (context, snapshot) {
        final position = snapshot.data ?? player.position;
        return Text(
          '${_fmt(position)} / ${_fmt(total)}',
          style: TextStyle(
            fontSize: 11,
            color: context.neutral(0.35),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

/// Two local shortcuts side by side so they cost one band instead of two cards.
class _ShortcutBand extends StatelessWidget {
  const _ShortcutBand({
    required this.stacked,
    required this.dailyCount,
    required this.onDaily,
    required this.historyDetail,
    required this.onHistory,
  });

  final bool stacked;
  final int dailyCount;
  final VoidCallback onDaily;
  final String historyDetail;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final daily = _ShortcutCard(
      icon: Icons.auto_awesome_rounded,
      title: '每日推荐',
      detail: dailyCount > 0 ? '$dailyCount 首 · 每天 0 点更新' : '听几首后开始生成',
      accent: true,
      onTap: onDaily,
    );
    final history = _ShortcutCard(
      icon: Icons.history_rounded,
      title: '收听记录',
      detail: historyDetail,
      onTap: onHistory,
    );
    if (stacked) {
      return Column(
        children: [daily, const SizedBox(height: 8), history],
      );
    }
    return Row(
      children: [
        Expanded(child: daily),
        const SizedBox(width: 8),
        Expanded(child: history),
      ],
    );
  }
}

class _ShortcutCard extends StatelessWidget {
  const _ShortcutCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
    this.accent = false,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tint = accent ? AppColors.accent : context.neutral(0.6);
    return ClickCursor(
      child: Material(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 58,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.subtleBorder),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: tint),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.42),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: context.neutral(0.25)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Source chips. Like myMusic, the selected source is the page's scope: it only
/// decides where charts are read from, not where playback comes from.
class _SourceChips extends StatelessWidget {
  const _SourceChips({
    required this.sources,
    required this.selected,
    required this.onSelect,
  });

  final List<SourceInfo> sources;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    if (sources.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: sources.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final source = sources[index];
          final active = source.id == selected;
          return ClickCursor(
            child: GestureDetector(
              onTap: () => onSelect(source.id),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.accent.withValues(alpha: 0.14)
                      : context.subtleFill,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: active
                        ? AppColors.accent.withValues(alpha: 0.45)
                        : context.subtleBorder,
                  ),
                ),
                child: Text(
                  source.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? AppColors.accent : context.neutral(0.62),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({
    required this.title,
    required this.subtitle,
    this.action,
    this.onAction,
  });

  final String title;
  final String subtitle;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
                  ),
                ],
              ],
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

/// #1 of the featured chart: a tinted card with a big rank numeral instead of a
/// row, so the top of a chart reads as a destination rather than a list item.
class _ChartSpotlight extends StatelessWidget {
  const _ChartSpotlight({
    required this.song,
    required this.playing,
    required this.onPlay,
  });

  final Song song;
  final bool playing;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return LayoutBuilder(
      builder: (context, constraints) {
        // Phones get a smaller spotlight: at ~300dp of width the numeral, a
        // 68dp cover and the play button leave the title with nothing.
        final tight = constraints.maxWidth < 420;
        final coverSize = tight ? 52.0 : 68.0;
        return ClickCursor(
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: onPlay,
              onSecondaryTap: () => showSongActions(context, song),
              borderRadius: BorderRadius.circular(14),
              hoverColor: AppColors.accent.withValues(alpha: 0.06),
              child: ConstrainedBox(
                // On a stacked layout the row would otherwise stretch the whole
                // column and leave a lake of empty space before the play button.
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                padding: EdgeInsets.fromLTRB(tight ? 12 : 16, 12, tight ? 8 : 14, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.accent.withValues(alpha: 0.22)),
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      AppColors.accent.withValues(alpha: 0.18),
                      AppColors.accent.withValues(alpha: 0.03),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NO.',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: AppColors.accent.withValues(alpha: 0.8),
                          ),
                        ),
                        Text(
                          '1',
                          style: TextStyle(
                            fontSize: tight ? 28 : 36,
                            height: 0.95,
                            fontWeight: FontWeight.w900,
                            color: AppColors.accent,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(width: tight ? 10 : 14),
                    CoverArt(
                      url: app.api.coverUrl(song.cover, source: song.source),
                      size: coverSize,
                      radius: 10,
                      seed: song.name,
                    ),
                    SizedBox(width: tight ? 10 : 14),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: tight ? 14 : 16,
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [song.artist, if (song.album.isNotEmpty) song.album].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: context.neutral(0.55)),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: tight ? 4 : 10),
                    IconButton.filled(
                      onPressed: onPlay,
                      tooltip: '播放全部',
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: AppColors.onAccent,
                        minimumSize: Size.square(tight ? 36 : 40),
                        padding: EdgeInsets.all(tight ? 6 : 8),
                      ),
                      icon: Icon(
                        playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                        size: tight ? 20 : 24,
                      ),
                    ),
                  ],
                ),
              ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One ranked row: numeral, optional cover, title/artist, duration, more.
class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.song,
    required this.rank,
    required this.queue,
    required this.index,
    this.selected = false,
    this.playing = false,
    this.showCover = true,
  });

  final Song song;
  final int rank;
  final List<Song> queue;
  final int index;
  final bool selected;
  final bool playing;
  final bool showCover;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final top = rank <= 3;
    return Material(
      color: selected ? AppColors.accent.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(8),
        hoverColor: context.neutral(0.05),
        onTap: () => playSongList(context, queue, index),
        onSecondaryTap: () => showSongActions(context, song),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: top ? FontWeight.w800 : FontWeight.w600,
                    color: top ? AppColors.accent : context.neutral(0.32),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (showCover) ...[
                CoverArt(
                  url: app.api.coverUrl(song.cover, source: song.source),
                  size: 36,
                  radius: 7,
                  seed: song.name,
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (playing) ...[
                          Icon(Icons.graphic_eq_rounded, size: 13, color: AppColors.accent),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: playing ? AppColors.accent : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: context.neutral(0.42)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (song.duration > 0)
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.neutral(0.3),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '更多',
                onPressed: () => showSongActions(context, song),
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: context.neutral(0.35)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoreCharts extends StatelessWidget {
  const _MoreCharts({
    required this.charts,
    required this.sourceName,
    required this.onOpen,
    required this.columns,
    this.limit = 6,
    this.onAll,
  });

  final List<TopList> charts;
  final String sourceName;
  final ValueChanged<TopList> onOpen;
  final int columns;
  final int limit;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    final shown = charts.take(limit).toList();
    final rows = <Widget>[];
    for (var i = 0; i < shown.length; i += columns) {
      final slice = shown.sublist(
        i,
        (i + columns) > shown.length ? shown.length : i + columns,
      );
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + columns < shown.length ? 14 : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(
                  child: c < slice.length
                      ? _ChartCard(
                          chart: slice[c],
                          sourceName: sourceName,
                          onTap: () => onOpen(slice[c]),
                        )
                      : const SizedBox(),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '更多榜单',
          subtitle: '$sourceName · ${charts.length} 个',
          action: onAll == null ? null : '全部榜单',
          onAction: onAll,
        ),
        ...rows,
      ],
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.chart,
    required this.sourceName,
    required this.onTap,
  });

  final TopList chart;
  final String sourceName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final source = chart.source.isEmpty ? sourceName : app.sourceName(chart.source);
    final detail = chart.updateFrequency.isNotEmpty
        ? chart.updateFrequency
        : (chart.trackCount > 0 ? '${chart.trackCount} 首' : source);
    return ClickCursor(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverArt(
                    url: app.api.coverUrl(chart.cover, source: chart.source),
                    size: double.infinity,
                    radius: 0,
                    seed: chart.name,
                    icon: Icons.leaderboard_rounded,
                  ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onTap,
                      hoverColor: Colors.black.withValues(alpha: 0.12),
                      child: Container(
                        alignment: Alignment.bottomRight,
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.play_circle_fill_rounded,
                          size: 26,
                          color: Colors.white.withValues(alpha: 0.9),
                          shadows: const [
                            Shadow(color: Colors.black54, blurRadius: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            chart.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: context.neutral(0.4)),
          ),
        ],
      ),
    );
  }
}

class _HotSection extends StatelessWidget {
  const _HotSection({
    required this.songs,
    required this.sourceName,
    required this.twoColumn,
    required this.player,
    required this.onPlayAll,
  });

  final List<Song> songs;
  final String sourceName;
  final bool twoColumn;
  final PlayerController player;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    Widget row(int index) {
      final song = songs[index];
      return _RankRow(
        song: song,
        rank: index + 1,
        queue: songs,
        index: index,
        showCover: false,
        selected: player.current?.key == song.key,
        playing: player.playing && player.current?.key == song.key,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '平台热歌',
          subtitle: '$sourceName · ${songs.length} 首',
          action: '播放全部',
          onAction: onPlayAll,
        ),
        if (!twoColumn)
          ...List.generate(songs.length, row)
        else
          for (var i = 0; i < songs.length; i += 2)
            Row(
              children: [
                Expanded(child: row(i)),
                const SizedBox(width: 12),
                Expanded(
                  child: i + 1 < songs.length ? row(i + 1) : const SizedBox(),
                ),
              ],
            ),
      ],
    );
  }
}
