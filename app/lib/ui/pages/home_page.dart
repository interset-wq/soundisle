import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/daily_mix.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart';
import 'playlists_page.dart';
import 'toplists_page.dart';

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
  List<Playlist> _recommend = const [];
  List<Song> _hot = const [];
  List<TopList> _topLists = const [];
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
    List<Playlist> recommend = const [];
    List<Song> hot = const [];
    List<TopList> topLists = const [];

    try {
      recommend = await api.recommend('netease');
    } catch (_) {
      try {
        recommend = await api.recommend('qq');
      } catch (_) {}
    }
    try {
      hot = await api.hotSongs('netease', limit: 20);
    } catch (_) {
      try {
        hot = await api.hotSongs('qq', limit: 20);
      } catch (_) {}
    }
    try {
      final groups = await api.topLists(sources: const ['netease']);
      topLists = groups.expand((e) => e.lists).take(8).toList();
    } catch (_) {
      try {
        final groups = await api.topLists(sources: const ['qq']);
        topLists = groups.expand((e) => e.lists).take(8).toList();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _recommend = recommend;
      _hot = hot;
      _topLists = topLists;
      _loading = false;
      if (recommend.isEmpty && hot.isEmpty && topLists.isEmpty) {
        _error = '网络连接失败，请检查网络后下拉刷新';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop;
    final contentWidth =
        MediaQuery.sizeOf(context).width.clamp(0.0, kHomeMaxWidth) - 40;
    // Two rows of 160px recommendation cards, whatever the window width.
    final recommendColumns = ((contentWidth + 14) / (160 + 14))
        .floor()
        .clamp(1, 20);
    final recommendLimit = desktop ? recommendColumns * 2 : 20;
    final local = app.localSongs.take(6).toList();
    // Deterministic for the whole day; cheap to rebuild (local data only).
    final daily = buildDailyMix(
      favorites: app.favorites?.songs ?? const [],
      recent: app.recentSongs,
      filler: _hot,
    );
    final rows = <Widget>[
      if (app.recentSongs.isNotEmpty) ...[
        SectionHeader(
          title: '最近播放',
          subtitle: '继续上次的旋律',
          action: '播放全部',
          onAction: () => playSongList(context, app.recentSongs, 0),
        ),
        if (desktop)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                for (var index = 0;
                    index < app.recentSongs.take(12).length;
                    index++)
                  HoverLift(
                    child: _RecentSongCard(
                      song: app.recentSongs[index],
                      coverUrl: app.api.coverUrl(
                        app.recentSongs[index].cover,
                        source: app.recentSongs[index].source,
                      ),
                      onTap: () => playSongList(context, app.recentSongs, index),
                    ),
                  ),
              ],
            ),
          )
        else
          SizedBox(
            height: 176,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: app.recentSongs.take(12).length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final song = app.recentSongs[index];
                return HoverLift(
                  child: _RecentSongCard(
                    song: song,
                    coverUrl: app.api.coverUrl(song.cover, source: song.source),
                    onTap: () => playSongList(context, app.recentSongs, index),
                  ),
                );
              },
            ),
          ),
      ],
      if (daily.isNotEmpty) ...[
        SectionHeader(
          title: '每日推荐',
          subtitle: '根据你的听歌习惯，每天更新',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            borderRadius: BorderRadius.circular(18),
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  colors: [
                    AppColors.accent.withValues(alpha: 0.16),
                    AppColors.accentAlt.withValues(alpha: 0.07),
                  ],
                ),
              ),
              child: InkWell(
                mouseCursor: SystemMouseCursors.click,
                borderRadius: BorderRadius.circular(18),
                onTap: () => openPlaylist(
                  context,
                  Playlist(
                    id: '',
                    name: '每日推荐',
                    creator: '每日自动混音',
                    description:
                        '根据你的喜欢与最近播放生成，每天 0 点更新',
                    trackCount: daily.length,
                  ),
                  initialSongs: daily,
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 24,
                        color: AppColors.accent,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '每日推荐',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${daily.length} 首 · 点我开始播放',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.neutral(0.55),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 30,
                        color: AppColors.accent,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
      if (_recommend.isNotEmpty) ...[
        SectionHeader(
          title: '为你推荐',
          subtitle: '根据热门趋势挑选',
          action: '全部',
          onAction: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const PlaylistsPage()),
          ),
        ),
        if (desktop)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 14,
              runSpacing: 18,
              children: [
                for (final playlist in _recommend.take(recommendLimit))
                  HoverLift(
                    child: PlaylistCard(
                      playlist: playlist,
                      width: 160,
                      onTap: () => openPlaylist(context, playlist),
                    ),
                  ),
              ],
            ),
          )
        else
          SizedBox(
            height: 222,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: _recommend.length.clamp(0, 20),
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final playlist = _recommend[index];
                return HoverLift(
                  child: PlaylistCard(
                    playlist: playlist,
                    width: 142,
                    onTap: () => openPlaylist(context, playlist),
                  ),
                );
              },
            ),
          ),
      ],
      if (_hot.isNotEmpty) ...[
        SectionHeader(
          title: '热门单曲',
          subtitle: '此刻大家都在听',
          action: '播放全部',
          onAction: () => playSongList(context, _hot, 0),
        ),
        ..._hotRows(context, player, desktop),
      ],
      if (_topLists.isNotEmpty) ...[
        SectionHeader(
          title: '排行榜',
          subtitle: '实时更新的热门榜单',
          action: '全部榜单',
          onAction: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const TopListsPage())),
        ),
        if (desktop)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final topList in _topLists)
                  TopListCard(
                    topList: topList,
                    width: 224,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TopListSongsPage(topList: topList),
                      ),
                    ),
                  ),
              ],
            ),
          )
        else
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: _topLists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final topList = _topLists[index];
                return TopListCard(
                  topList: topList,
                  width: 208,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => TopListSongsPage(topList: topList),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
      if (local.isNotEmpty) ...[
        SectionHeader(
          title: '本地音乐',
          subtitle: '已下载 ${app.localSongs.length} 首',
          action: '查看全部',
          onAction: widget.onOpenLibrary,
        ),
        ...local.take(4).toList().asMap().entries.map((entry) {
          final index = entry.key;
          final song = entry.value;
          return SongTile(
            song: song,
            queue: app.localSongs,
            index: index,
            dense: true,
            showSource: false,
            selected: player.current?.key == song.key,
            playing: player.playing && player.current?.key == song.key,
          );
        }),
      ],
      const SizedBox(height: 30),
    ];

    return ContentFrame(
      maxWidth: kHomeMaxWidth,
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(child: _hero(context, app)),
            if (_loading)
              const SliverToBoxAdapter(
                child: SizedBox(height: 420, child: LoadingList(count: 6)),
              )
            else if (_error != null)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 320,
                  child: EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: '加载失败',
                    subtitle: _error,
                    action: FilledButton(
                      onPressed: _load,
                      child: const Text('重试'),
                    ),
                  ),
                ),
              )
            else
              SliverList(delegate: SliverChildListDelegate(rows)),
          ],
        ),
      ),
    );
  }

  /// Hot songs use two columns on desktop so the row does not stretch across
  /// the whole window with a mostly empty right side.
  List<Widget> _hotRows(
    BuildContext context,
    PlayerController player,
    bool desktop,
  ) {
    final hot = _hot.take(8).toList();
    Widget tile(int index) {
      final song = hot[index];
      return SongTile(
        song: song,
        queue: _hot,
        index: index,
        selected: player.current?.key == song.key,
        playing: player.playing && player.current?.key == song.key,
        dense: true,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${index + 1}',
              style: TextStyle(fontSize: 11, color: context.neutral(0.25)),
            ),
            const SizedBox(width: 2),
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
    }

    if (!desktop) return [for (var i = 0; i < hot.length; i++) tile(i)];
    return [
      for (var i = 0; i < hot.length; i += 2)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(child: tile(i)),
              const SizedBox(width: 8),
              Expanded(
                child: i + 1 < hot.length ? tile(i + 1) : const SizedBox(),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _hero(BuildContext context, AppState app) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hour = DateTime.now().hour;
    final greeting = hour < 6
        ? '夜深了'
        : hour < 12
        ? '早上好'
        : hour < 18
        ? '下午好'
        : '晚上好';
    // Keep room for large system font sizes so the hero never overflows.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final heroHeight = 230 + (textScale - 1).clamp(0.0, 0.8) * 120;
    return SizedBox(
      height: heroHeight,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? const [
                          Color(0xFF241D4F),
                          Color(0xFF12101F),
                          Color(0xFF0A0A11),
                        ]
                      : const [
                          Color(0xFFE6E0FF),
                          Color(0xFFF2EFFC),
                          Color(0xFFF7F6FB),
                        ],
                  stops: const [0, 0.55, 1],
                ),
              ),
            ),
          ),
          Positioned(
            right: -60,
            top: -70,
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppColors.accent.withValues(alpha: 0.5),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: -40,
            bottom: -90,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppColors.accentAlt.withValues(alpha: 0.26),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const BrandMark(size: 34, radius: 11),
                      const SizedBox(width: 10),
                      const Text(
                        '声屿',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${app.localSongs.length} 首本地歌曲',
                        style: TextStyle(
                          fontSize: 10,
                          color: context.neutral(0.35),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    greeting,
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '想听点什么？',
                    style: TextStyle(
                      fontSize: 14,
                      color: context.neutral(0.48),
                    ),
                  ),
                  const Spacer(),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Semantics(
                        button: true,
                        label: '搜索歌曲、歌手、歌单或粘贴链接',
                        child: Material(
                      color: context.neutral(0.09),
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        mouseCursor: SystemMouseCursors.click,
                        onTap: widget.onOpenSearch,
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          height: 50,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: context.subtleBorder),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                size: 21,
                                color: context.neutral(0.5),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '搜索歌曲、歌手、歌单或粘贴链接',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: context.neutral(0.4),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: context.neutral(0.08),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  '全网',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  ),
                  ),
                  const SizedBox(height: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentSongCard extends StatelessWidget {
  const _RecentSongCard({
    required this.song,
    required this.coverUrl,
    required this.onTap,
  });

  final Song song;
  final String coverUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 112,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoverArt(url: coverUrl, size: 112, radius: 14, seed: song.name),
            const SizedBox(height: 8),
            Text(
              song.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              song.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.42)),
            ),
          ],
        ),
      ),
    );
  }
}
