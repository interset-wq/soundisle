import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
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
import 'collection_page.dart';
import 'history_page.dart';
import 'playlists_page.dart';
import 'toplists_page.dart';

/// Home is a "what was I doing" page rather than a store front: continue the
/// current track, then the songs that just landed in the library, then the
/// user's own playlists. Online discovery (hot songs, rankings, recommendations)
/// stays below that, so a local-first library is never buried under charts.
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
    final narrow = MediaQuery.sizeOf(context).width < AppBreakpoints.desktop;
    final horizontal = narrow ? 16.0 : 24.0;

    final local = app.localSongs;
    final playlists = app.collections
        .where((collection) => !collection.isFavorites)
        .toList();
    // Deterministic for the whole day; cheap to rebuild (local data only).
    final daily = buildDailyMix(
      favorites: app.favorites?.songs ?? const [],
      recent: app.recentSongs,
      filler: _hot,
    );
    final lastPlayed =
        app.recentSongs.isNotEmpty ? app.recentSongs.first : null;

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, narrow ? 12 : 18, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _Greeting(
            greeting: _greeting(),
            detail: _greetingDetail(app, lastPlayed),
            onShuffle: () => _shufflePlay(context, app, player),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, narrow ? 14 : 18, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _ContinueHero(
            player: player,
            coverUrl: (song) => app.api.coverUrl(song.cover, source: song.source),
            onOpenPlayer: () => app.setNowPlayingOpen(true),
          ),
        ),
      ),
      if (daily.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _DailyMixRow(
              count: daily.length,
              onTap: () => openPlaylist(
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
            ),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _ListenRow(
            detail: app.recentSongs.isEmpty
                ? '还没有播放记录，听一首就会开始记录'
                : '最近听了 ${app.recentSongs.length} 首 · 播放次数与最常听排行',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistoryPage()),
            ),
          ),
        ),
      ),
      if (local.isNotEmpty) ...[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _SectionTitle(
              title: '最近添加',
              detail: '按入库时间排序',
              action: '查看全部 ${local.length} 首',
              onAction: widget.onOpenLibrary,
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _MediaRow(
              narrow: narrow,
              children: [
                for (final song in local.take(12))
                  _MediaCard(
                    title: song.name,
                    subtitle: song.artist,
                    coverUrl: app.api.coverUrl(song.cover, source: song.source),
                    seed: song.name,
                    onTap: () => playSongList(context, local, local.indexOf(song)),
                  ),
              ],
            ),
          ),
        ),
      ],
      if (playlists.isNotEmpty) ...[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _SectionTitle(
              title: '我的歌单',
              detail: '${playlists.length} 个歌单',
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _MediaRow(
              narrow: narrow,
              children: [
                for (final playlist in playlists)
                  _MediaCard(
                    title: playlist.name,
                    subtitle: '${playlist.songs.length} 首',
                    coverUrl: app.api.coverUrl(
                      playlist.cover.isNotEmpty
                          ? playlist.cover
                          : (playlist.songs.isNotEmpty
                                ? playlist.songs.first.cover
                                : ''),
                      source: playlist.songs.isNotEmpty
                          ? playlist.songs.first.source
                          : '',
                    ),
                    seed: playlist.name,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CollectionPage(id: playlist.id),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
      if (_loading)
        const SliverToBoxAdapter(
          child: SizedBox(height: 360, child: LoadingList(count: 5)),
        )
      else if (_error != null) ...[
        if (local.isEmpty && playlists.isEmpty && daily.isEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 300,
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: '暂时什么都没有',
                subtitle: '$_error\n也可以先把本地音乐扫描进曲库。',
                action: FilledButton(
                  onPressed: _load,
                  child: const Text('重试'),
                ),
              ),
            ),
          ),
      ] else ...[
        if (_hot.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 30, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _SectionTitle(
                title: '热门单曲',
                detail: '此刻大家都在听',
                action: '播放全部',
                onAction: () => playSongList(context, _hot, 0),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 12),
            sliver: SliverToBoxAdapter(
              child: Column(children: _hotRows(context, player, narrow)),
            ),
          ),
        ],
        if (_topLists.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _SectionTitle(
                title: '排行榜',
                detail: '实时更新',
                action: '全部榜单',
                onAction: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const TopListsPage())),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _MediaRow(
                narrow: narrow,
                minItem: 168,
                children: [
                  for (final topList in _topLists)
                    _TopListTile(topList: topList),
                ],
              ),
            ),
          ),
        ],
        if (_recommend.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _SectionTitle(
                title: '为你推荐',
                detail: '根据热门趋势挑选',
                action: '全部',
                onAction: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const PlaylistsPage())),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
            sliver: SliverToBoxAdapter(
              child: _MediaRow(
                narrow: narrow,
                children: [
                  for (final playlist in _recommend.take(12))
                    _MediaCard(
                      title: playlist.name,
                      subtitle: playlist.creator,
                      coverUrl: app.api.coverUrl(
                        playlist.cover,
                        source: playlist.source,
                      ),
                      seed: playlist.name,
                      onTap: () => openPlaylist(context, playlist),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 28)),
    ];

    return ContentFrame(
      maxWidth: 1200,
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: slivers,
        ),
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 6) return '夜深了';
    if (hour < 12) return '早上好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  /// One line of context under the greeting: what was playing, and how big the
  /// library is. Either half may be missing on a fresh install.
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

  /// Shuffle plays everything the user is most likely to want: the local
  /// library when it is big enough, otherwise the recent history.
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

  /// Hot songs use two columns on desktop so the row does not stretch across
  /// the whole window with a mostly empty right side.
  List<Widget> _hotRows(
    BuildContext context,
    PlayerController player,
    bool narrow,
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

    if (narrow) return [for (var i = 0; i < hot.length; i++) tile(i)];
    return [
      for (var i = 0; i < hot.length; i += 2)
        Row(
          children: [
            Expanded(child: tile(i)),
            const SizedBox(width: 8),
            Expanded(
              child: i + 1 < hot.length ? tile(i + 1) : const SizedBox(),
            ),
          ],
        ),
    ];
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({
    required this.greeting,
    required this.detail,
    required this.onShuffle,
  });

  final String greeting;
  final String detail;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                greeting,
                style: const TextStyle(
                  fontSize: 27,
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
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: onShuffle,
          icon: const Icon(Icons.shuffle_rounded, size: 15),
          label: const Text('随机播放'),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            side: BorderSide(color: context.subtleBorder),
            foregroundColor: context.neutral(0.75),
            textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// The "继续播放" card: cover, what it is, where it is, and two actions. Uses the
/// same cover-derived wash as the album header so the page keeps one accent.
class _ContinueHero extends StatelessWidget {
  const _ContinueHero({
    required this.player,
    required this.coverUrl,
    required this.onOpenPlayer,
  });

  final PlayerController player;
  final String Function(Song song) coverUrl;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < AppBreakpoints.desktop;
    // Phones get their own tier: the desktop hero (196px, 108px cover, a
    // labelled 继续 button) eats a third of a 667px-tall screen, and the phone
    // shell already shows the same song in the mini player right below.
    final phone = width < 560;
    final current = player.current;
    final fallback = app.recentSongs.isNotEmpty ? app.recentSongs.first : null;
    final song = current ?? fallback;
    if (song == null) return const _EmptyHero();

    final isCurrent = current?.key == song.key;
    final queue = isCurrent ? player.queue : app.recentSongs;
    final index = isCurrent ? player.index : 0;
    final cover = coverUrl(song);
    final height = phone ? 110.0 : (narrow ? 196.0 : 182.0);
    final coverSize = phone ? 72.0 : (narrow ? 108.0 : 148.0);

    final meta = <String>[
      if (song.artist.isNotEmpty) song.artist,
      if (song.album.isNotEmpty) song.album,
    ].join(' · ');
    final format = song.ext.toUpperCase();

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(narrow ? 14 : 12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover.isNotEmpty)
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: CachedNetworkImage(
                  imageUrl: cover,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.92),
                    Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.72),
                    Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.34),
                  ],
                  stops: const [0, 0.46, 1],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 1,
              child: ColoredBox(color: context.subtleBorder),
            ),
            Padding(
              padding: EdgeInsets.all(phone ? 12 : (narrow ? 14 : 20)),
              child: Row(
                children: [
                  ClickCursor(
                    child: GestureDetector(
                      onTap: onOpenPlayer,
                      child: CoverArt(
                        url: cover,
                        size: coverSize,
                        radius: 10,
                        seed: song.name,
                      ),
                    ),
                  ),
                  SizedBox(width: phone ? 12 : (narrow ? 14 : 24)),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!phone)
                          Text(
                            isCurrent ? '继续播放' : '上次听到',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                              color: AppColors.accent,
                            ),
                          ),
                        SizedBox(
                          height: phone ? 0 : (narrow ? 5 : 7),
                        ),
                        GestureDetector(
                          onTap: onOpenPlayer,
                          child: Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: phone ? 17 : (narrow ? 21 : 27),
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                              height: 1.15,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          [
                            if (meta.isNotEmpty) meta,
                            if (format.isNotEmpty) format,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: phone ? 10.5 : (narrow ? 11.5 : 12.5),
                            color: context.neutral(0.5),
                          ),
                        ),
                        SizedBox(height: phone ? 6 : (narrow ? 8 : 12)),
                        _HeroProgress(
                          player: player,
                          active: isCurrent,
                          fallback: Duration(seconds: song.duration),
                          onSeek: isCurrent
                              ? (fraction) {
                                  final total = player.effectiveDuration;
                                  if (total.inMilliseconds <= 0) return;
                                  player.seek(
                                    Duration(
                                      milliseconds:
                                          (total.inMilliseconds * fraction).round(),
                                    ),
                                  );
                                }
                              : null,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: phone ? 8 : (narrow ? 10 : 18)),
                  if (phone)
                    FilledButton(
                      onPressed: () {
                        if (isCurrent) {
                          player.toggle();
                        } else {
                          playSongList(context, queue, index, openPlayer: false);
                        }
                      },
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(38, 38),
                        fixedSize: const Size(38, 38),
                      ),
                      child: Icon(
                        isCurrent && player.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 20,
                      ),
                    )
                  else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!narrow)
                        OutlinedButton.icon(
                          onPressed: onOpenPlayer,
                          icon: const Icon(Icons.open_in_full_rounded, size: 14),
                          label: const Text('沉浸'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            side: BorderSide(color: context.subtleBorder),
                            foregroundColor: context.neutral(0.78),
                            textStyle: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (!narrow) const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () {
                          if (isCurrent) {
                            player.toggle();
                          } else {
                            playSongList(context, queue, index, openPlayer: false);
                          }
                        },
                        icon: Icon(
                          isCurrent && player.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 17,
                        ),
                        label: Text(
                          isCurrent && player.playing ? '暂停' : '继续',
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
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

class _HeroProgress extends StatelessWidget {
  const _HeroProgress({
    required this.player,
    required this.active,
    required this.fallback,
    required this.onSeek,
  });

  final PlayerController player;
  final bool active;
  final Duration fallback;
  final ValueChanged<double>? onSeek;

  String _fmt(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final total = active ? player.effectiveDuration : fallback;
    // Capped at 280px on desktop, but the card has to give way on a phone where
    // the cover and the actions already take most of the row.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StreamBuilder<Duration>(
            stream: active ? player.player.positionStream : null,
            builder: (context, snapshot) {
              final position = active
                  ? (snapshot.data ?? player.position)
                  : Duration.zero;
              final fraction = total.inMilliseconds <= 0
                  ? 0.0
                  : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
              return LayoutBuilder(
                builder: (context, constraints) {
                  Widget track = Stack(
                    children: [
                      Container(
                        width: double.infinity,
                        height: 3,
                        decoration: BoxDecoration(
                          color: context.neutral(0.16),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: fraction.toDouble(),
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: AppColors.accent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  );
                  if (onSeek == null) return track;
                  return MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) {
                        final width = constraints.maxWidth;
                        if (width <= 0) return;
                        onSeek!(details.localPosition.dx / width);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: track,
                      ),
                    ),
                  );
                },
              );
            },
          ),
          const SizedBox(height: 4),
          Text(
            '${_fmt(active ? player.position : Duration.zero)} / ${_fmt(total)}',
            style: TextStyle(
              fontSize: 11,
              color: context.neutral(0.4),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHero extends StatelessWidget {
  const _EmptyHero();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 150,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.music_note_rounded, size: 26, color: context.neutral(0.35)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '还没有在播放的歌曲',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '从曲库里挑一首，或在上方搜索在线音乐',
                  style: TextStyle(fontSize: 12.5, color: context.neutral(0.45)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyMixRow extends StatelessWidget {
  const _DailyMixRow({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClickCursor(
      child: Material(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.subtleBorder),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 20, color: AppColors.accent),
                const SizedBox(width: 12),
                const Text(
                  '每日推荐',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$count 首 · 根据喜欢与最近播放生成，每天 0 点更新',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
                  ),
                ),
                Icon(Icons.play_circle_fill_rounded, size: 26, color: AppColors.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Entry card for the listening history page, styled like the daily mix row so
/// the two shortcuts read as one group.
class _ListenRow extends StatelessWidget {
  const _ListenRow({required this.detail, required this.onTap});

  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClickCursor(
      child: Material(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.subtleBorder),
            ),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 20, color: AppColors.accent),
                const SizedBox(width: 12),
                const Text(
                  '收听记录',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: context.neutral(0.35),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    this.detail,
    this.action,
    this.onAction,
  });

  final String title;
  final String? detail;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(width: 9),
            Text(
              detail!,
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.35)),
            ),
          ],
          const Spacer(),
          if (action != null)
            ClickCursor(
              child: InkWell(
                onTap: onAction,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    action!,
                    style: TextStyle(fontSize: 12, color: context.neutral(0.45)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A row of square cards: grid on desktop, horizontal scroller on phones.
class _MediaRow extends StatelessWidget {
  const _MediaRow({
    required this.children,
    required this.narrow,
    this.minItem = 124,
  });

  final List<Widget> children;
  final bool narrow;
  final double minItem;

  /// Gap between cards. Constant because every row on home uses the same
  /// rhythm; keeping it here avoids threading a value through four call sites.
  static const double _gap = 16;

  @override
  Widget build(BuildContext context) {
    if (narrow) {
      final size = minItem < 140 ? 128.0 : 152.0;
      return SizedBox(
        height: size + 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(width: _gap - 4),
          itemBuilder: (context, index) =>
              SizedBox(width: size, child: children[index]),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = ((width + _gap) / (minItem + _gap)).floor().clamp(2, 8);
        final itemWidth = (width - _gap * (columns - 1)) / columns;
        return Wrap(
          spacing: _gap,
          runSpacing: 18,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _MediaCard extends StatelessWidget {
  const _MediaCard({
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.seed,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String coverUrl;
  final String seed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HoverLift(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.maxWidth;
                return CoverArt(
                  url: coverUrl,
                  size: size,
                  radius: 10,
                  seed: seed,
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: context.neutral(0.4)),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopListTile extends StatelessWidget {
  const _TopListTile({required this.topList});

  final TopList topList;

  @override
  Widget build(BuildContext context) {
    return HoverLift(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => TopListSongsPage(topList: topList)),
        ),
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: context.subtleFill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.accent.withValues(alpha: 0.55),
                      AppColors.accentAlt.withValues(alpha: 0.4),
                    ],
                  ),
                ),
                child: const Icon(
                  Icons.bar_chart_rounded,
                  size: 19,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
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
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      topList.updateFrequency.isEmpty
                          ? '实时更新'
                          : topList.updateFrequency,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: context.neutral(0.35)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
