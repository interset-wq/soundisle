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
import '../widgets/page_scaffold.dart';
import '../widgets/song_list_locator.dart';
import '../widgets/song_tile.dart';

class TopListsPage extends StatefulWidget {
  const TopListsPage({super.key});

  @override
  State<TopListsPage> createState() => _TopListsPageState();
}

class _TopListsPageState extends State<TopListsPage> {
  String _source = 'netease';
  List<TopList> _lists = const [];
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
    final sources = app.enabledSources.where((e) => e.topList).toList();
    if (sources.isNotEmpty && !sources.any((e) => e.id == _source)) {
      _source = sources.first.id;
    }
    return PageScaffold(
      title: '排行榜',
      subtitle: sources.isEmpty ? null : '${_lists.length} 个榜单',
      toolbar: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final source in sources)
            PagePill(
              label: source.name,
              selected: source.id == _source,
              onTap: () {
                setState(() => _source = source.id);
                _load();
              },
            ),
        ],
      ),
      child: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const LoadingList(count: 8)
            : _error != null
            ? EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '加载失败',
                subtitle: _error,
                action: FilledButton(
                  onPressed: _load,
                  child: const Text('重试'),
                ),
              )
            : _lists.isEmpty
            ? EmptyState(
                icon: Icons.leaderboard_outlined,
                title: '暂无榜单',
                subtitle: '当前音源没有返回榜单，换个音源或重新加载试试',
                action: FilledButton(
                  onPressed: _load,
                  child: const Text('重新加载'),
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) => GridView.builder(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  // Two cards only when each can hold a full chart name; with
                  // the queue dock open the content column is usually too
                  // narrow for that, and truncating every card helps nobody.
                  crossAxisCount: constraints.maxWidth >= 840 ? 2 : 1,
                  mainAxisExtent: 76,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 8,
                ),
                itemCount: _lists.length,
                itemBuilder: (context, index) {
                  final topList = _lists[index];
                  return _TopListRow(
                    topList: topList,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TopListSongsPage(topList: topList),
                      ),
                    ),
                    );
                  },
                ),
              ),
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
    return Material(
      color: context.neutral(0.04),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(10),
        hoverColor: context.neutral(0.06),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Row(
            children: [
              CoverArt(
                url: cover,
                size: 56,
                radius: 8,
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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (topList.updateFrequency.isNotEmpty)
                          topList.updateFrequency
                        else if (topList.trackCount > 0)
                          '${topList.trackCount} 首',
                        if (topList.description.isNotEmpty) topList.description,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.38),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: context.neutral(0.25)),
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
                  style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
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
          controller: listController,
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
                    mainAxisExtent: kSongRowExtent,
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
