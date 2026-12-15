import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_tile.dart';
import 'playlist_page.dart';

/// Artist detail page modelled on the phone layout of the reference app:
/// a full-bleed photo hero with the name and counts on top of the scrim, a
/// "play hot songs" button, then 热门歌曲 / 专辑 / 简介 tabs.
///
/// NetEase fills the profile from its public artist endpoints. Other sources
/// are aggregated by name in the core, so the hero falls back to an accent
/// gradient and the album grid is derived from the hot songs.
class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.source,
    this.id = '',
    this.name = '',
    this.avatar = '',
  });

  final String source;
  final String id;
  final String name;

  /// A cover shown immediately while the profile loads.
  final String avatar;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  ArtistDetail? _detail;
  bool _loading = true;
  String? _error;
  int _tab = 0;

  List<ArtistAlbum> _albums = [];
  int _albumPage = 1;
  bool _hasMoreAlbums = false;
  bool _loadingAlbums = false;
  String? _albumsError;

  String get _displayName {
    final name = _detail?.profile.name.trim() ?? '';
    return name.isEmpty ? widget.name.trim() : name;
  }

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
      final detail = await api.artist(
        source: widget.source,
        id: widget.id,
        name: widget.name,
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _albums = detail.albums;
        _hasMoreAlbums = detail.hasMoreAlbums;
        _albumPage = 1;
        _albumsError = null;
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

  Future<void> _loadMoreAlbums() async {
    if (_loadingAlbums || !_hasMoreAlbums) return;
    final detail = _detail;
    if (detail == null) return;
    final api = context.read<ApiClient>();
    setState(() {
      _loadingAlbums = true;
      _albumsError = null;
    });
    try {
      final page = await api.artistAlbums(
        source: widget.source,
        id: widget.id.isNotEmpty ? widget.id : detail.profile.id,
        name: widget.name.isNotEmpty ? widget.name : detail.profile.name,
        page: _albumPage + 1,
      );
      if (!mounted) return;
      final seen = _albums.map((album) => album.id.isNotEmpty ? album.id : album.name).toSet();
      setState(() {
        _albums = [
          ..._albums,
          ...page.albums.where((album) => seen.add(album.id.isNotEmpty ? album.id : album.name)),
        ];
        _albumPage = page.page;
        _hasMoreAlbums = page.hasMore;
        _loadingAlbums = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _albumsError = error is ApiException ? error.message : '$error';
        _loadingAlbums = false;
      });
    }
  }

  void _playHot({bool shuffle = false}) {
    final songs = _detail?.songs ?? const <Song>[];
    if (songs.isEmpty) return;
    final queue = [...songs];
    if (shuffle) queue.shuffle();
    playSongList(context, queue, 0);
  }

  void _openAlbum(ArtistAlbum album) {
    final source = album.source.isNotEmpty ? album.source : widget.source;
    // Derived albums have no platform id; open the album page with the songs we
    // already know instead of asking the core for a detail it cannot serve.
    final initialSongs = album.id.isEmpty
        ? (_detail?.songs ?? const <Song>[])
            .where((song) => song.album.trim() == album.name.trim())
            .toList()
        : null;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistPage(
          source: source,
          id: album.id,
          name: album.name,
          cover: album.cover,
          creator: album.artist,
          description: album.description,
          trackCount: album.trackCount,
          initialSongs: initialSongs,
          type: 'album',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    if (_loading && detail == null) {
      return PageScaffold(
        title: _displayName.isEmpty ? '歌手' : _displayName,
        child: const LoadingList(count: 8),
      );
    }
    if (detail == null) {
      return PageScaffold(
        title: _displayName.isEmpty ? '歌手' : _displayName,
        child: EmptyState(
          icon: Icons.person_off_rounded,
          title: '歌手没有加载出来',
          subtitle: _error,
          action: FilledButton(onPressed: _load, child: const Text('重试')),
        ),
      );
    }

    final profile = detail.profile;
    final player = context.watch<PlayerController>();
    final app = context.watch<AppState>();
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop;
    final songColumns = songListColumns(context);
    final albums = _albums;

    return Scaffold(
      bottomNavigationBar: const PageMiniPlayer(),
      body: ContentFrame(
        maxWidth: kListMaxWidth,
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                expandedHeight: wide ? 380 : 330,
                pinned: true,
                backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                leading: const CoverBackButton(),
                flexibleSpace: FlexibleSpaceBar(
                  background: _hero(context, profile, wide),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Row(
                    children: [
                      FilledButton.icon(
                        onPressed: detail.songs.isEmpty ? null : () => _playHot(),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: AppColors.onAccent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: const Text(
                          '播放热门',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: '随机播放',
                        onPressed: detail.songs.isEmpty
                            ? null
                            : () => _playHot(shuffle: true),
                        icon: const Icon(Icons.shuffle_rounded, size: 19),
                      ),
                      const Spacer(),
                      if (profile.source.isNotEmpty)
                        SourceBadge(name: app.sourceName(profile.source)),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(
                    children: [
                      PagePill(
                        label: '热门歌曲',
                        selected: _tab == 0,
                        onTap: () => setState(() => _tab = 0),
                      ),
                      const SizedBox(width: 8),
                      PagePill(
                        label: '专辑',
                        count: profile.albumCount > 0
                            ? profile.albumCount
                            : albums.length,
                        selected: _tab == 1,
                        onTap: () => setState(() => _tab = 1),
                      ),
                      const SizedBox(width: 8),
                      PagePill(
                        label: '简介',
                        selected: _tab == 2,
                        onTap: () => setState(() => _tab = 2),
                      ),
                    ],
                  ),
                ),
              ),
              if (_tab == 0) ...[
                if (detail.songs.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.music_off_rounded,
                      title: '这位歌手还没有歌曲',
                      subtitle: detail.derivedAlbums
                          ? '这个平台没有歌手接口，按名字也没有搜到歌曲。'
                          : '稍后重试，或换一个平台搜索。',
                      action: FilledButton(
                        onPressed: _load,
                        child: const Text('重试'),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: songColumns,
                        mainAxisExtent: kSongRowExtent,
                        crossAxisSpacing: 8,
                      ),
                      itemCount: detail.songs.length,
                      itemBuilder: (context, index) {
                        final song = detail.songs[index];
                        final selected = player.current?.key == song.key;
                        return SongTile(
                          song: song,
                          queue: detail.songs,
                          index: index,
                          dense: true,
                          selected: selected,
                          playing: player.playing && selected,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.neutral(0.25),
                                ),
                              ),
                              const SizedBox(width: 4),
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
              ],
              if (_tab == 1) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                    child: Text(
                      detail.derivedAlbums
                          ? '从歌曲里整理出 ${albums.length} 张专辑'
                          : profile.albumCount > 0
                              ? '共 ${profile.albumCount} 张专辑'
                              : '按发行时间排序',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.42),
                      ),
                    ),
                  ),
                ),
                if (albums.isEmpty && _albumsError != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: '专辑没有加载出来',
                      subtitle: _albumsError,
                      action: FilledButton(
                        onPressed: _load,
                        child: const Text('重试'),
                      ),
                    ),
                  )
                else if (albums.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.album_rounded,
                      title: '没有找到专辑',
                      subtitle: '这个平台没有给出这位歌手的专辑。',
                    ),
                  )
                else ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 200,
                        mainAxisExtent: 242,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 18,
                      ),
                      itemCount: albums.length,
                      itemBuilder: (context, index) => _AlbumCard(
                        album: albums[index],
                        onTap: () => _openAlbum(albums[index]),
                      ),
                    ),
                  ),
                  if (_hasMoreAlbums || _albumsError != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Center(
                          child: _albumsError != null
                              ? TextButton.icon(
                                  onPressed: _loadMoreAlbums,
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('重试加载更多'),
                                )
                              : TextButton.icon(
                                  onPressed: _loadingAlbums ? null : _loadMoreAlbums,
                                  icon: const Icon(
                                    Icons.expand_more_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    _loadingAlbums ? '正在加载…' : '加载更多专辑',
                                  ),
                                ),
                        ),
                      ),
                    ),
                ],
              ],
              if (_tab == 2)
                SliverToBoxAdapter(
                  child: _AboutTab(profile: profile),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hero(BuildContext context, ArtistProfile profile, bool wide) {
    final app = context.watch<AppState>();
    final photo = app.api.coverUrl(
      profile.avatar.isNotEmpty ? profile.avatar : widget.avatar,
      source: profile.source.isNotEmpty ? profile.source : widget.source,
    );
    final background = Theme.of(context).scaffoldBackgroundColor;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (photo.isNotEmpty)
          CachedNetworkImage(
            imageUrl: photo,
            fit: BoxFit.cover,
            memCacheWidth: 1024,
            filterQuality: FilterQuality.medium,
            errorWidget: (_, _, _) => _heroFallback(context),
          )
        else
          _heroFallback(context),
        // Top scrim keeps the back button visible; the bottom scrim carries the
        // white name and counts.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.42),
                Colors.black.withValues(alpha: 0.08),
                background.withValues(alpha: 0.55),
                background.withValues(alpha: 0.92),
              ],
              stops: const [0, 0.32, 0.78, 1],
            ),
          ),
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                profile.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: wide ? 40 : 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: wide ? -0.9 : -0.4,
                  height: 1.08,
                  color: Colors.white,
                ),
              ),
              if (profile.alias.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  profile.alias,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ],
              if (_stats(profile).isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 22,
                  runSpacing: 8,
                  children: [
                    for (final stat in _stats(profile))
                      _HeroStat(value: stat.$1, label: stat.$2),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _heroFallback(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.accent.withValues(alpha: 0.38),
            AppColors.accentAlt.withValues(alpha: 0.18),
            background,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.person_rounded,
          size: 132,
          color: Colors.white.withValues(alpha: 0.14),
        ),
      ),
    );
  }

  List<(String, String)> _stats(ArtistProfile profile) {
    return [
      if (profile.songCount > 0) (_compact(profile.songCount), '首歌曲'),
      if (profile.albumCount > 0) (_compact(profile.albumCount), '张专辑'),
      if (profile.fans > 0) (_compact(profile.fans), '位粉丝'),
      if (profile.mvCount > 0) (_compact(profile.mvCount), '支 MV'),
    ];
  }

  String _compact(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)}亿';
    }
    if (value >= 10000) {
      return '${(value / 10000).toStringAsFixed(value >= 100000 ? 0 : 1)}万';
    }
    return '$value';
  }
}

class _HeroStat extends StatelessWidget {
  const _HeroStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Colors.white.withValues(alpha: 0.66),
          ),
        ),
      ],
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({required this.album, required this.onTap});

  final ArtistAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cover = app.api.coverUrl(album.cover, source: album.source);
    final subtitle = [
      if (album.year.isNotEmpty) album.year,
      if (album.type.trim().isNotEmpty) album.type.trim(),
    ].join(' · ');
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.maxWidth;
        return InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CoverArt(
                url: cover,
                size: size,
                radius: 12,
                seed: album.name,
                icon: Icons.album_rounded,
              ),
              const SizedBox(height: 8),
              Text(
                album.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle.isNotEmpty
                    ? subtitle
                    : album.trackCount > 0
                        ? '${album.trackCount} 首'
                        : '专辑',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: context.neutral(0.42),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AboutTab extends StatelessWidget {
  const _AboutTab({required this.profile});

  final ArtistProfile profile;

  @override
  Widget build(BuildContext context) {
    final paragraphs = profile.description
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final style = TextStyle(
      fontSize: 13,
      height: 1.7,
      color: context.neutral(0.72),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (profile.alias.trim().isNotEmpty) ...[
            Text(
              '别名：${profile.alias}',
              style: TextStyle(fontSize: 12.5, color: context.neutral(0.5)),
            ),
            const SizedBox(height: 12),
          ],
          if (paragraphs.isEmpty)
            Text(
              '这位歌手还没有简介。',
              style: TextStyle(fontSize: 13, color: context.neutral(0.42)),
            )
          else
            for (final paragraph in paragraphs) ...[
              Text(paragraph, style: style),
              const SizedBox(height: 12),
            ],
          if (profile.link.trim().isNotEmpty)
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse(profile.link),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('在浏览器中打开'),
            ),
        ],
      ),
    );
  }
}
