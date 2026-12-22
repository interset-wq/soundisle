import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/bilibili_meta_dialog.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/export_flow.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_list_locator.dart';
import '../widgets/song_tile.dart';
import 'settings/settings_shell.dart';

class TopListsPage extends StatefulWidget {
  const TopListsPage({super.key});

  @override
  State<TopListsPage> createState() => _TopListsPageState();
}

class _TopListsPageState extends State<TopListsPage> {
  String _source = '';
  List<TopList> _lists = const [];
  bool _loading = true;
  String? _error;
  bool _autoScheduled = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<SourceInfo> _chartSources(AppState app) => [
    for (final source in app.enabledSources)
      if (source.topLists && source.topListSongs) source,
  ];

  Future<void> _load() async {
    final app = context.read<AppState>();
    final sources = _chartSources(app);
    if (sources.isEmpty) {
      if (mounted) {
        setState(() {
          _lists = const [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    if (!sources.any((e) => e.id == _source)) {
      _source = sources.first.id;
    }
    final api = context.read<ApiClient>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await api.topLists(sources: [_source]);
      final group = groups.firstWhere(
        (e) => e.source == _source,
        orElse: () => const TopListGroup(source: '', name: ''),
      );
      if (!mounted) return;
      setState(() {
        _lists = group.lists;
        _error = group.error.isEmpty ? null : group.error;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ApiException ? error.message : '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final sources = _chartSources(app);
    if (sources.isNotEmpty && !sources.any((e) => e.id == _source)) {
      _source = sources.first.id;
      if (!_autoScheduled) {
        _autoScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _autoScheduled = false;
          if (mounted) _load();
        });
      }
    } else if (sources.isEmpty && !_loading && _lists.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _lists = const [];
            _error = null;
          });
        }
      });
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                floating: false,
                title: const Text('\u5168\u90e8\u699c\u5355'),
                actions: [
                  IconButton(
                    tooltip: '\u5237\u65b0',
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              if (sources.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.leaderboard_outlined,
                    title: '当前没有支持榜单的音源',
                    subtitle:
                        '已启用的音源都不提供榜单功能。可以到「设置 → 音源」开启网易云、QQ 音乐、酷狗等支持榜单的音源。',
                    action: FilledButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SettingsPage()),
                      ),
                      child: const Text('去音源设置'),
                    ),
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Text(
                      _loading
                          ? '\u6b63\u5728\u52a0\u8f7d\u699c\u5355\u2026'
                          : '${_lists.length} \u4e2a\u699c\u5355',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.neutral(0.46),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final source in sources) ...[
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(source.name),
                                selected: source.id == _source,
                                onSelected: (_) {
                                  setState(() => _source = source.id);
                                  _load();
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (_loading)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 280,
                            mainAxisExtent: 96,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                          ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => const _TopListSkeletonCard(),
                        childCount: 8,
                      ),
                    ),
                  )
                else if (_error != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: '\u52a0\u8f7d\u5931\u8d25',
                      subtitle: _error,
                      action: FilledButton(
                        onPressed: _load,
                        child: const Text('\u91cd\u8bd5'),
                      ),
                    ),
                  )
                else if (_lists.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.leaderboard_outlined,
                      title: '\u6682\u65e0\u699c\u5355',
                      subtitle: '\u5f53\u524d\u97f3\u6e90\u6ca1\u6709\u8fd4\u56de\u699c\u5355\u3002',
                      action: FilledButton(
                        onPressed: _load,
                        child: const Text('\u91cd\u65b0\u52a0\u8f7d'),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 320,
                            mainAxisExtent: 96,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final topList = _lists[index];
                        return _TopListRow(
                          topList: topList,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  TopListSongsPage(topList: topList),
                            ),
                          ),
                        );
                      }, childCount: _lists.length),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TopListSkeletonCard extends StatelessWidget {
  const _TopListSkeletonCard();
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.06);
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 12,
                  width: 120,
                  decoration: BoxDecoration(
                    color: base,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  height: 10,
                  width: 72,
                  decoration: BoxDecoration(
                    color: base,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopListRow extends StatelessWidget {
  const _TopListRow({required this.topList, this.onTap});
  final TopList topList;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cover = app.api.coverUrl(topList.cover, source: topList.source);
    final scheme = Theme.of(context).colorScheme;
    final meta = [
      if (topList.updateFrequency.isNotEmpty) topList.updateFrequency,
      if (topList.trackCount > 0) '${topList.trackCount} \u9996',
    ].join(' \u00b7 ');
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        hoverColor: AppColors.accent.withValues(alpha: 0.05),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Row(
            children: [
              CoverArt(
                url: cover,
                size: 72,
                radius: 14,
                seed: topList.name,
                icon: Icons.leaderboard_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      topList.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.46),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: context.neutral(0.28),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TopListSongsPage extends StatefulWidget {
  const TopListSongsPage({super.key, required this.topList});

  final TopList topList;

  @override
  State<TopListSongsPage> createState() => _TopListSongsPageState();
}

class _TopListSongsPageState extends State<TopListSongsPage>
    with SongListLocator<TopListSongsPage> {
  List<Song> _songs = const [];
  bool _loading = true;
  String? _error;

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
      final songs = await api.toplistSongs(
        widget.topList.source,
        widget.topList.id,
      );
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ApiException ? error.message : '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final topList = widget.topList;
    final cover = app.api.coverUrl(topList.cover, source: topList.source);
    final currentIndex = currentSongIndex(_songs, player);
    final songColumns = songListColumns(context);
    final sideInset = contentSideInset(context, kListMaxWidth);
    final fabInset = sideInset > 16 ? sideInset - 16 : 0.0;
    return PageScaffold(
      title: topList.name,
      scrollHeader: true,
      floatingActionButton: currentIndex < 0
          ? null
          : Padding(
              padding: EdgeInsets.only(right: fabInset),
              child: FloatingActionButton.small(
                tooltip: '定位当前播放',
                backgroundColor: Theme.of(context).colorScheme.surface,
                foregroundColor: AppColors.accent,
                onPressed: () =>
                    revealCurrentSong(_songs, player, columns: songColumns),
                child: const Icon(Icons.gps_fixed_rounded, size: 20),
              ),
            ),
      actions: [
        HeadAction(
          tooltip: '导出到设备',
          icon: Icons.devices_other_rounded,
          onTap: () => showExportSheet(
            context,
            selectors: {
              'toplists': [
                {'source': topList.source, 'id': topList.id},
              ],
            },
            subtitle: '来源：榜单「${topList.name}」',
            initialName: topList.name,
          ),
        ),
        HeadAction(
          tooltip: '下载榜单',
          icon: Icons.download_rounded,
          onTap: () async {
            if (_songs.isEmpty) return;
            final targets = await confirmBilibiliMetadata(context, _songs);
            if (targets == null) return;
            final result = await app.downloadSongs(targets);
            if (context.mounted) {
              showAppSnack(context, app.describeDownloadEnqueue(result));
            }
          },
        ),
      ],
      header: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          CoverArt(
            url: cover,
            size: 96,
            radius: 10,
            seed: topList.name,
            icon: Icons.leaderboard_rounded,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '排行榜',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                    color: AppColors.accent,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  topList.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${app.sourceName(topList.source)} · '
                  '${topList.updateFrequency.isEmpty ? '${_songs.length} 首' : topList.updateFrequency}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.neutral(0.42),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      toolbar: SizedBox(
        height: 30,
        child: FilledButton.icon(
          onPressed: _songs.isEmpty
              ? null
              : () => playSongList(context, _songs, 0),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 17),
          label: Text('播放全部 ${_songs.length}'),
        ),
      ),
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          key: scrollKey,
          primary: true,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            if (_loading)
              const SliverToBoxAdapter(
                child: SizedBox(height: 320, child: LoadingList(count: 8)),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: '加载失败',
                  subtitle: _error,
                  action: FilledButton(
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverGrid.builder(
                  key: sliverKey,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: songColumns,
                    mainAxisExtent: songRowExtent(context),
                    crossAxisSpacing: 8,
                  ),
                  itemCount: _songs.length,
                  itemBuilder: (context, index) {
                    final song = _songs[index];
                    final rank = song.extra['rank'] ?? '${index + 1}';
                    final playing = player.current?.key == song.key;
                    return SongTile(
                      key: rowKeyAt(index, currentIndex),
                      song: song,
                      queue: _songs,
                      index: index,
                      dense: true,
                      selected: playing,
                      playing: player.playing && playing,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 24,
                            child: Text(
                              rank,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: index < 3 ? 14 : 11,
                                fontWeight: index < 3
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: index < 3
                                    ? AppColors.accent
                                    : context.neutral(0.28),
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.more_horiz_rounded,
                              size: 19,
                              color: context.neutral(0.4),
                            ),
                            onPressed: () => showSongActions(context, song),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          ],
        ),
      ),
    );
  }
}
