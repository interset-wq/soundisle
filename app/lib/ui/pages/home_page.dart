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
import '../widgets/failure_text.dart';
import '../widgets/pills.dart';
import '../widgets/song_tile.dart';
import 'toplists_page.dart';

part 'home_page.widgets.dart';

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
    // Home only ever shows a platform the user kept switched on. Without this
    // an empty source asked the core for everything and the spotlight could
    // land on a platform that is hidden from every picker (a stale 汽水音乐
    // was the first group to answer).
    final enabled = context
        .read<AppState>()
        .enabledSources
        .map((s) => s.id)
        .toList(growable: false);
    var request = source ?? _source;
    if (request.isNotEmpty && enabled.isNotEmpty && !enabled.contains(request)) {
      request = enabled.first;
    }
    setState(() {
      _loading = true;
      _error = null;
      if (source != null) {
        _source = source;
        _charts = const [];
        _featured = const [];
        _hot = const [];
        // 清空后立即显示骨架屏（LoadingList），不保留旧内容。
      }
    });

    List<TopList> charts = const [];
    List<Song> featured = const [];
    List<Song> hot = const [];
    String? error;
    String resolved = request;

    try {
      final groups = await api.topLists(
        sources: request.isEmpty ? enabled : [request],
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
          hot = await api.hotSongs(resolved, limit: 10);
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
        _error = friendlyFailure(error);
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

    final chartSources = _chartSources(app);
    final featured = _charts.isNotEmpty ? _charts.first : null;
    final more = _charts.skip(1).toList();

    final bar = _ChartBar(
      enabled: !_loading,
      onShuffle: () => _shufflePlay(context, app, player),
      onRefresh: () => _load(source: _source),
    );
    final chips = PillRow(
      items: [for (final s in chartSources) PillItem(s.id, s.name)],
      selected: _source,
      onSelect: (id) {
        if (id == _source) return;
        _load(source: id);
      },
    );
    // The bar is two buttons; on a desktop the source chips share its row
    // instead of each getting one, which puts the first chart 40px higher.
    final inlineBar = width >= 760;

    final slivers = <Widget>[
      // The desktop shell shows the destination title in its own top bar; the
      // phone shell has none, so the page opens with a large left-aligned
      // title that collapses into the pinned header while scrolling. 随机 and
      // 刷新 live in the bar's action row: top right at rest, header right
      // once collapsed.
      if (!usesDesktopShell(context))
        LargeTitleBar(
          title: '榜单',
          subtitle: _source.isEmpty
              ? '综合'
              : app.sourceName(_source),
          actions: [
            IconButton(
              tooltip: '搜索',
              onPressed: widget.onOpenSearch,
              icon: const Icon(Icons.search_rounded, size: 21),
            ),
            IconButton(
              tooltip: '随机播放',
              onPressed: _loading
                  ? null
                  : () => _shufflePlay(context, app, player),
              icon: const Icon(Icons.shuffle_rounded, size: 20),
            ),
            IconButton(
              tooltip: '刷新榜单',
              onPressed: _loading ? null : () => _load(source: _source),
              icon: const Icon(Icons.refresh_rounded, size: 21),
            ),
            const SizedBox(width: 4),
          ],
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, phone ? 4 : 12, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: !usesDesktopShell(context)
              // The phone bar owns the shuffle/refresh actions; only the
              // source chips stay in the content.
              ? chips
              : inlineBar
                  ? Row(
                      children: [
                        Expanded(child: chips),
                        const SizedBox(width: 16),
                        bar,
                      ],
                    )
                  : Column(
                      children: [
                        bar,
                        const SizedBox(height: 12),
                        chips,
                      ],
                    ),
        ),
      ),
      if (_loading && _charts.isEmpty)
        const SliverToBoxAdapter(child: _ToplistSkeleton())
      else if (_charts.isEmpty && _hot.isEmpty)
        SliverToBoxAdapter(
          child: SizedBox(
            height: 320,
            child: EmptyState(
              icon: Icons.wifi_off_rounded,
              title: '榜单没有加载出来',
              subtitle: '${_error ?? '可能是网络问题'}\n也可以先换个音源。',
              action: FilledButton(onPressed: () => _load(), child: const Text('重试')),
            ),
          ),
        )
      else ...[
        if (featured != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 18, horizontal, 0),
            sliver: SliverToBoxAdapter(
              // 形态切换必须看内容列的实际宽度：队列面板等会压缩内容列，
              // 只按窗口宽度判定时，双列列表形态会在窄列里溢出。
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 主推列实际可用宽 = 内容列 - 320(更多榜单) - 26(间距)；
                  // 低于 ~420px 时列表形态放不下，回退到 Hero 卡片。
                  final twoPaneNow =
                      twoPane && constraints.maxWidth - 346 >= 420;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      twoPaneNow
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _featuredBlock(
                                    context,
                                    player,
                                    featured,
                                  ),
                                ),
                                const SizedBox(width: 26),
                                SizedBox(
                                  width: 320,
                                  child: _MoreCharts(
                                    charts: more,
                                    sourceName: app.sourceName(_source),
                                    onOpen: (chart) =>
                                        _openChart(context, chart),
                                    columns: 2,
                                    limit: 4,
                                    onAll: () => _openAllCharts(context),
                                  ),
                                ),
                              ],
                            )
                          : _HeroBlock(
                              chart: featured,
                              songs: _featured,
                              onPlay: () => _playChart(context, featured),
                              onOpen: () => _openChart(context, featured),
                            ),
                      // Hero 形态（含队列面板压窄内容列时）没有右侧更多榜单，
                      // 入口条带必须跟着回退，否则其他榜单就没有入口了。
                      if (!twoPaneNow && more.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        _ChartStrip(
                          charts: more,
                          sourceName: app.sourceName(_source),
                          onOpen: (chart) => _openChart(context, chart),
                          onAll: () => _openAllCharts(context),
                        ),
                      ],
                    ],
                  );
                },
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
    return LayoutBuilder(
      builder: (context, constraints) {
        // 双列模式下主推列可能被压到两三百像素：这时从"列表"形态降级为
        // 紧凑卡片（标题 + 聚光卡 + 少量排名），整行按钮换成可换行布局。
        final compact = constraints.maxWidth < 360;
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
              // 紧凑卡片只展示前两名排名行，其余交给"查看完整榜单"。
              for (var i = 1; i < (compact ? 3 : _featured.length); i++)
                _RankRow(
                  song: _featured[i],
                  rank: i + 1,
                  queue: _featured,
                  index: i,
                  selected: player.current?.key == _featured[i].key,
                  playing: player.playing && player.current?.key == _featured[i].key,
                ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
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
      },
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
    for (final info in app.enabledSources) {
      add(info);
    }
    return ordered;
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
