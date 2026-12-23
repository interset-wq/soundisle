import 'dart:async';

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
import '../widgets/media_cards.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_tile.dart';

/// Artist page: a presentation derived from the existing raw search rows.
///
/// Nothing here is sent back to the core or written to provider data. The
/// searches for songs and albums reuse `GET /api/v1/search` with only enabled
/// sources that support that search type, keep provider order, and dedupe rows
/// only for display.
class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.name,
    this.cover = '',
    this.source = '',
  });

  final String name;
  final String cover;
  final String source;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _FetchResult {
  const _FetchResult({this.response, this.error});

  final SearchResponse? response;
  final String? error;
}

String _normalize(String value) => value.trim().toLowerCase();

/// Whether a provider artist/creator field names [artist].
///
/// Providers write collaborators with different punctuation; callers pass each
/// split token. Contains matching keeps names such as "周杰伦 (Jay Chou)" and
/// "周杰伦 / 费玉清" useful while staying anchored on the artist itself.
bool artistFieldMatches(String candidate, String artist) {
  final target = _normalize(artist);
  final value = _normalize(candidate);
  if (target.isEmpty || value.isEmpty) return false;
  return value == target || value.contains(target);
}

bool _songMatchesArtist(Song song, String artist) {
  final tokens = splitArtistNames(song.displayArtist);
  if (tokens.any((token) => artistFieldMatches(token, artist))) return true;
  return artistFieldMatches(song.displayArtist, artist);
}

List<T> _dedupe<T>(Iterable<T> rows, String Function(T row) keyOf) {
  final seen = <String>{};
  final result = <T>[];
  for (final row in rows) {
    if (seen.add(keyOf(row))) result.add(row);
  }
  return result;
}

/// Top songs derived from one raw song search response.
///
/// Rows that name the artist are kept in provider order. When sparse provider
/// metadata does not carry the artist field, the returned rows themselves are
/// the fallback so the page does not go blank while the raw data exists.
List<Song> artistSongsFrom(SearchResponse response, String artist) {
  final all = <Song>[for (final group in response.groups) ...group.songs];
  if (all.isEmpty) return const [];
  final matched = all
      .where((song) => _songMatchesArtist(song, artist))
      .toList(growable: false);
  final source = matched.isNotEmpty ? matched : all;
  return _dedupe(source, (song) => song.key);
}

/// Albums derived from one raw album search response, matching the creator.
List<Playlist> artistAlbumsFrom(SearchResponse response, String artist) {
  final all = <Playlist>[
    for (final group in response.groups) ...group.playlists,
  ];
  if (all.isEmpty) return const [];
  final matched = all
      .where((album) => artistFieldMatches(album.creator, artist))
      .toList(growable: false);
  final source = matched.isNotEmpty ? matched : all;
  return _dedupe(source, (album) => album.key);
}

List<String> _failedSourceNames(SearchResponse? response) {
  if (response == null) return const [];
  final names = <String>[];
  final seen = <String>{};
  for (final group in response.groups) {
    if (group.error.isEmpty || group.skipped) continue;
    final name = group.name.trim().isNotEmpty
        ? group.name.trim()
        : group.source;
    if (name.isNotEmpty && seen.add(name)) names.add(name);
  }
  return names;
}

class _ArtistPageState extends State<ArtistPage> {
  bool _loading = true;
  String? _songsError;
  String? _albumsError;
  List<Song> _songs = const [];
  List<Playlist> _albums = const [];
  List<String> _songSourceFailures = const [];
  List<String> _albumSourceFailures = const [];
  String _cover = '';
  String _coverSource = '';
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  List<String>? _sourcesFor(String type) {
    final app = context.read<AppState>();
    // Before the registry arrives (or in lightweight hosts) mirror the search
    // page fallback; once it is present, only enabled supporting sources are
    // queried.
    if (app.sources.isEmpty) return const ['netease'];
    return [
      for (final source in app.enabledSources)
        if (source.searchFor(type)) source.id,
    ];
  }

  Future<_FetchResult> _fetch(String type, List<String>? sources) async {
    if (sources == null || sources.isEmpty) return const _FetchResult();
    try {
      final response = await context.read<ApiClient>().search(
        query: widget.name.trim(),
        type: type,
        sources: sources,
        limit: 100,
      );
      return _FetchResult(response: response);
    } catch (error) {
      return _FetchResult(
        error: error is ApiException ? error.message : '$error',
      );
    }
  }

  Future<void> _load() async {
    final name = widget.name.trim();
    final generation = ++_generation;
    if (name.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _songs = const [];
        _albums = const [];
        _songsError = null;
        _albumsError = null;
        _songSourceFailures = const [];
        _albumSourceFailures = const [];
      });
      return;
    }
    final songSources = _sourcesFor('song');
    final albumSources = _sourcesFor('album');
    setState(() {
      _loading = true;
      _songsError = null;
      _albumsError = null;
    });
    final results = await Future.wait([
      _fetch('song', songSources),
      _fetch('album', albumSources),
    ]);
    if (!mounted || generation != _generation) return;
    final songResult = results[0];
    final albumResult = results[1];
    final songs = songResult.response == null
        ? const <Song>[]
        : artistSongsFrom(songResult.response!, name);
    final albums = albumResult.response == null
        ? const <Playlist>[]
        : artistAlbumsFrom(albumResult.response!, name);
    setState(() {
      _loading = false;
      _songsError = songResult.error;
      _albumsError = albumResult.error;
      _songs = songs;
      _albums = albums;
      _songSourceFailures = _failedSourceNames(songResult.response);
      _albumSourceFailures = _failedSourceNames(albumResult.response);
      if (widget.cover.isEmpty) {
        final songCover = songs.where((song) => song.cover.isNotEmpty);
        if (songCover.isNotEmpty) {
          _cover = songCover.first.cover;
          _coverSource = songCover.first.source;
        } else {
          final albumCover = albums.where((album) => album.cover.isNotEmpty);
          if (albumCover.isNotEmpty) {
            _cover = albumCover.first.cover;
            _coverSource = albumCover.first.source;
          } else {
            _cover = '';
            _coverSource = '';
          }
        }
      }
    });
  }

  void _playAll() {
    if (_songs.isEmpty) return;
    playSongList(context, _songs, 0);
  }

  void _shuffleAll() {
    if (_songs.isEmpty) return;
    context.read<PlayerController>().setPlayMode(PlaybackMode.shuffle);
    playSongList(context, _songs, 0);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final name = widget.name.trim();
    final rawCover = widget.cover.isNotEmpty ? widget.cover : _cover;
    final coverSource = widget.cover.isNotEmpty ? widget.source : _coverSource;
    final cover = rawCover.isEmpty
        ? ''
        : app.api.coverUrl(rawCover, source: coverSource);
    final failedSources = <String>{
      ..._songSourceFailures,
      ..._albumSourceFailures,
    }.toList(growable: false);
    final hasContent = _songs.isNotEmpty || _albums.isNotEmpty;
    final bothFailed = _songsError != null && _albumsError != null;
    final hasError = _songsError != null || _albumsError != null;

    return PageScaffold(
      title: name,
      scrollHeader: true,
      actions: [
        HeadAction(
          tooltip: '刷新',
          icon: Icons.refresh_rounded,
          onTap: _loading ? () {} : () => unawaited(_load()),
        ),
      ],
      header: _ArtistHeader(
        name: name,
        cover: cover,
        songCount: _songs.length,
        albumCount: _albums.length,
        loading: _loading,
        onPlayAll: _songs.isEmpty ? null : _playAll,
        onShuffle: _songs.isEmpty ? null : _shuffleAll,
      ),
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            if (_loading)
              const SliverToBoxAdapter(
                child: SizedBox(height: 340, child: LoadingList(count: 8)),
              )
            else if (bothFailed && !hasContent)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: '加载歌手页失败',
                  subtitle: _songsError ?? _albumsError ?? '请稍后重试',
                  action: FilledButton(
                    onPressed: () => unawaited(_load()),
                    child: const Text('重试'),
                  ),
                ),
              )
            else if (!hasContent && !hasError)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.music_off_rounded,
                  title: '没有找到相关歌曲',
                  subtitle:
                      '当前启用的音源没有返回「$name」的歌曲或专辑，'
                      '可以到「设置 → 音源」开启更多平台再试。',
                  action: OutlinedButton(
                    onPressed: () => unawaited(_load()),
                    child: const Text('重新加载'),
                  ),
                ),
              )
            else ...[
              if (failedSources.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  sliver: SliverToBoxAdapter(
                    child: _PartialSourceNotice(
                      sources: failedSources,
                      onRetry: () => unawaited(_load()),
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: '热门歌曲',
                  count: _songs.isEmpty ? null : '${_songs.length} 首',
                ),
              ),
              if (_songsError != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  sliver: SliverToBoxAdapter(
                    child: _InlineError(
                      message: '歌曲加载失败：$_songsError',
                      onRetry: () => unawaited(_load()),
                    ),
                  ),
                )
              else if (_songs.isEmpty)
                const SliverToBoxAdapter(
                  child: _SectionEmpty(text: '当前音源没有返回相关歌曲'),
                )
              else
                _songSliver(player),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: '专辑',
                  count: _albums.isEmpty ? null : '${_albums.length} 张',
                ),
              ),
              if (_albumsError != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  sliver: SliverToBoxAdapter(
                    child: _InlineError(
                      message: '专辑加载失败：$_albumsError',
                      onRetry: () => unawaited(_load()),
                    ),
                  ),
                )
              else if (_albums.isEmpty)
                const SliverToBoxAdapter(
                  child: _SectionEmpty(text: '当前音源没有返回相关专辑'),
                )
              else
                _albumSliver(),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _songSliver(PlayerController player) {
    final columns = songListColumns(context);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: songRowExtent(context),
          crossAxisSpacing: 8,
        ),
        itemCount: _songs.length,
        itemBuilder: (context, index) {
          final song = _songs[index];
          final active = player.current?.key == song.key;
          return SongTile(
            song: song,
            queue: _songs,
            index: index,
            dense: true,
            selected: active,
            playing: player.playing && active,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '${index + 1}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: index < 3 ? 14 : 11,
                      fontWeight: index < 3 ? FontWeight.w800 : FontWeight.w500,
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
    );
  }

  Widget _albumSliver() {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        const spacing = 14.0;
        const horizontal = 20.0;
        final columns = width >= 1100
            ? 6
            : width >= 900
            ? 5
            : width >= 700
            ? 4
            : width >= 460
            ? 3
            : 2;
        final tileWidth =
            (width - horizontal * 2 - spacing * (columns - 1)) / columns;
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(horizontal, 0, horizontal, 8),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: 18,
              // Two-line album titles plus the creator line need a little more
              // than the search grid's ratio; reserve the extra height so
              // long titles never overflow their card.
              mainAxisExtent: tileWidth + 80,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final album = _albums[index];
              return HoverLift(
                child: PlaylistCard(
                  playlist: album,
                  width: tileWidth,
                  onTap: () => openPlaylist(context, album, type: 'album'),
                ),
              );
            }, childCount: _albums.length),
          ),
        );
      },
    );
  }
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({
    required this.name,
    required this.cover,
    required this.songCount,
    required this.albumCount,
    required this.loading,
    required this.onPlayAll,
    required this.onShuffle,
  });

  final String name;
  final String cover;
  final int songCount;
  final int albumCount;
  final bool loading;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final compact = MediaQuery.sizeOf(context).width < 560;
    final meta = loading
        ? '正在聚合当前启用音源的结果…'
        : [
            if (songCount > 0) '$songCount 首歌曲',
            if (albumCount > 0) '$albumCount 张专辑',
            if (songCount == 0 && albumCount == 0) '暂无匹配',
          ].join(' · ');
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: onPlayAll,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 19),
          label: const Text('播放全部'),
        ),
        OutlinedButton.icon(
          onPressed: onShuffle,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
            shape: const StadiumBorder(),
            side: BorderSide(color: AppColors.accent.withValues(alpha: 0.38)),
          ),
          icon: const Icon(Icons.shuffle_rounded, size: 17),
          label: const Text('随机播放'),
        ),
      ],
    );
    final avatar = CoverArt(
      url: cover,
      size: compact ? 84 : 108,
      radius: compact ? 42 : 54,
      seed: name,
      icon: Icons.mic_external_on_rounded,
    );
    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.accent.withValues(alpha: dark ? 0.24 : 0.13),
            AppColors.accentAlt.withValues(alpha: dark ? 0.10 : 0.07),
            Theme.of(context).colorScheme.surfaceContainerLow
                .withValues(alpha: 0.88),
          ],
        ),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.20)),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: 14),
                    Expanded(child: _identity(context, meta, showLabel: false)),
                  ],
                ),
                const SizedBox(height: 14),
                actions,
              ],
            )
          : Row(
              children: [
                avatar,
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _identity(context, meta),
                      const SizedBox(height: 12),
                      actions,
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _identity(BuildContext context, String meta, {bool showLabel = true}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showLabel)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              '歌手',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: AppColors.accent,
              ),
            ),
          ),
        if (showLabel) const SizedBox(height: 7),
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: showLabel ? 26 : 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            height: 1.18,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          meta,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: context.neutral(0.46)),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.count});

  final String title;
  final String? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text(
              count!,
              style: TextStyle(
                fontSize: 11.5,
                color: context.neutral(0.42),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionEmpty extends StatelessWidget {
  const _SectionEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
      ),
    );
  }
}

class _PartialSourceNotice extends StatelessWidget {
  const _PartialSourceNotice({required this.sources, required this.onRetry});

  final List<String> sources;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final names = sources.join('、');
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Icon(
            Icons.wifi_tethering_error_rounded,
            size: 18,
            color: context.neutral(0.55),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '部分音源暂时失败：$names。已显示其余音源的结果。',
              style: TextStyle(fontSize: 12, color: context.neutral(0.58)),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final danger = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF8A9A)
        : const Color(0xFFB3263C);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: danger.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: danger),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, height: 1.45, color: danger),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
