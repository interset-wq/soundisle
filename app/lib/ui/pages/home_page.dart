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
          actions: [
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
                  : _HeroBlock(
                      chart: featured,
                      songs: _featured,
                      onPlay: () => _playChart(context, featured),
                      onOpen: () => _openChart(context, featured),
                    ),
            ),
          ),
        if (!twoPane && more.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _ChartStrip(
                charts: more,
                sourceName: app.sourceName(_source),
                onOpen: (chart) => _openChart(context, chart),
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

/// The only chrome left above the charts: 随机播放 and a refresh, right aligned.
class _ChartBar extends StatelessWidget {
  const _ChartBar({
    required this.enabled,
    required this.onShuffle,
    required this.onRefresh,
  });

  final bool enabled;
  final VoidCallback onShuffle;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 560;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        OutlinedButton.icon(
          onPressed: onShuffle,
          icon: const Icon(Icons.shuffle_rounded, size: 15),
          label: Text(phone ? '随机' : '随机播放'),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 30),
            padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 13),
            side: BorderSide(color: context.subtleBorder),
            foregroundColor: context.neutral(0.75),
            textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 2),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '刷新榜单',
          onPressed: enabled ? onRefresh : null,
          icon: Icon(Icons.refresh_rounded, size: 19, color: context.neutral(0.55)),
        ),
      ],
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
    this.coverSize = 36,
  });

  final Song song;
  final int rank;
  final List<Song> queue;
  final int index;
  final bool selected;
  final bool playing;
  final bool showCover;
  final double coverSize;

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
                  size: coverSize,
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

/// 方案 A 英雄区：前三名封面拼贴 + 底部渐晕 + 大字榜单名 + 播放 FAB，
/// 整卡可点进榜单详情。全部由内置 Stack/InkWell/IconButton 组装。
class _HeroBlock extends StatelessWidget {
  const _HeroBlock({
    required this.chart,
    required this.songs,
    required this.onPlay,
    required this.onOpen,
  });

  final TopList chart;
  final List<Song> songs;
  final VoidCallback onPlay;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final covers = songs.take(3).toList();
    final meta = [
      chart.source.isEmpty
          ? '主推榜单'
          : app.sourceName(chart.source),
      if (chart.updateFrequency.isNotEmpty) chart.updateFrequency,
    ].join(' · ');

    Widget coverTile(Song? song) {
      return Expanded(
        child: CoverArt(
          url: song == null
              ? ''
              : app.api.coverUrl(song.cover, source: song.source),
          size: double.infinity,
          radius: 0,
          seed: song?.name ?? chart.name,
          icon: Icons.leaderboard_rounded,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 210,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (covers.isEmpty)
              CoverArt(
                url: app.api.coverUrl(chart.cover, source: chart.source),
                size: double.infinity,
                radius: 0,
                seed: chart.name,
                icon: Icons.leaderboard_rounded,
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 7, child: coverTile(covers.first)),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: coverTile(covers.length > 1 ? covers[1] : null),
                        ),
                        Expanded(
                          child: coverTile(covers.length > 2 ? covers[2] : null),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            // 底部渐晕，保证白字可读。
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Color(0xE606090B),
                    Color(0x5906090B),
                    Color(0x1406090B),
                  ],
                  stops: [0, 0.55, 1],
                ),
              ),
            ),
            // 整卡点击进详情；文字/FAB 在其后声明，保持可点。
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onOpen,
                  mouseCursor: SystemMouseCursors.click,
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 13,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meta,
                    style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 1,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                  Text(
                    chart.name.isEmpty ? '主推榜单' : chart.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                      color: Colors.white,
                    ),
                  ),
                  if (songs.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '①',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            fontStyle: FontStyle.italic,
                            color: AppColors.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '${songs.first.name} — ${songs.first.artist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: IconButton.filled(
                tooltip: '播放全部',
                onPressed: onPlay,
                icon: const Icon(Icons.play_arrow_rounded, size: 24),
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 方案 A 榜单卡带：横滑封面卡，显式高度（规避无界高度测量坑）。
class _ChartStrip extends StatelessWidget {
  const _ChartStrip({
    required this.charts,
    required this.sourceName,
    required this.onOpen,
    this.onAll,
  });

  final List<TopList> charts;
  final String sourceName;
  final ValueChanged<TopList> onOpen;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    final app = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '更多榜单',
          subtitle: '$sourceName · ${charts.length} 个',
          action: onAll == null ? null : '全部榜单',
          onAction: onAll,
        ),
        SizedBox(
          height: 130,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: charts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final chart = charts[index];
              return ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 96,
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
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0x99000000), Color(0x00000000)],
                            stops: [0, 0.6],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 9,
                        right: 8,
                        bottom: 8,
                        child: Text(
                          chart.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => onOpen(chart),
                          mouseCursor: SystemMouseCursors.click,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 榜单页骨架屏：与实际布局同构（英雄区 + 横滑卡带 + 热歌行），
/// 数据到达前的占位形状和真实 UI 一致。
class _ToplistSkeleton extends StatefulWidget {
  const _ToplistSkeleton();

  @override
  State<_ToplistSkeleton> createState() => _ToplistSkeletonState();
}

class _ToplistSkeletonState extends State<_ToplistSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.55, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 英雄区
            Container(
              height: 210,
              decoration: BoxDecoration(
                color: context.neutral(0.14),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            const SizedBox(height: 24),
            // “更多榜单”标题条
            Container(
              width: 96,
              height: 14,
              decoration: BoxDecoration(
                color: context.neutral(0.16),
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            const SizedBox(height: 12),
            // 横滑卡带
            SizedBox(
              height: 130,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: 4,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, _) => Container(
                  width: 96,
                  decoration: BoxDecoration(
                    color: context.neutral(0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            // 热歌行 × 6
            for (var i = 0; i < 6; i++) ...[
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: context.neutral(0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 150 + (i % 3) * 30,
                          height: 12,
                          decoration: BoxDecoration(
                            color: context.neutral(0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: 90,
                          height: 10,
                          decoration: BoxDecoration(
                            color: context.neutral(0.10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],
          ],
        ),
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
        showCover: true,
        coverSize: twoColumn ? 36 : 44,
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
