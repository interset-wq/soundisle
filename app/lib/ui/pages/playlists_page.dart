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
import '../widgets/mini_player.dart';
import '../widgets/song_tile.dart';

/// 全部歌单：按音源和分类浏览歌单，点开即可播放。
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  static const _pageSize = 30;

  String _source = 'netease';
  bool _bootstrapped = false;

  List<PlaylistCategory> _categories = const [];
  String _categoryId = '';
  String? _categoriesError;
  bool _categoriesLoading = false;

  List<Playlist> _playlists = const [];
  int _page = 1;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _loadToken = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    if (_categoriesLoading) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final token = ++_loadToken;
    setState(() {
      _categoriesLoading = true;
      _categories = const [];
      _categoryId = '';
      _categoriesError = null;
    });
    try {
      final groups = await api.categories(sources: [source]);
      if (!mounted || token != _loadToken) return;
      final group = groups.firstWhere(
        (e) => e.source == source,
        orElse: () => const CategoryGroup(source: '', name: ''),
      );
      final categories = group.categories;
      setState(() {
        _categoriesLoading = false;
        _categories = categories;
        _categoryId = categories.isNotEmpty ? categories.first.id : '';
        _categoriesError = categories.isEmpty
            ? (group.error.isEmpty ? null : group.error)
            : null;
      });
      if (categories.isEmpty) {
        setState(() => _playlists = const []);
        return;
      }
      await _loadPlaylists();
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _categoriesLoading = false;
        _playlists = const [];
        _categoriesError = error is ApiException ? error.message : '$error';
      });
    }
  }

  Future<void> _loadPlaylists() async {
    // Some sources use an empty category id for their "全部" bucket, so an
    // empty id is a valid request once categories have loaded.
    if (_categories.isEmpty) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final categoryId = _categoryId;
    final token = ++_loadToken;
    _page = 1;
    setState(() {
      _loading = true;
      _error = null;
      _playlists = const [];
      _hasMore = false;
    });
    try {
      final items = await api.categoryPlaylists(
        source,
        categoryId,
        page: 1,
        limit: _pageSize,
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _playlists = items;
        _hasMore = items.length >= _pageSize;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _error = error is ApiException ? error.message : '$error';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final categoryId = _categoryId;
    final nextPage = _page + 1;
    final token = _loadToken;
    setState(() => _loadingMore = true);
    try {
      final items = await api.categoryPlaylists(
        source,
        categoryId,
        page: nextPage,
        limit: _pageSize,
      );
      if (!mounted || token != _loadToken) return;
      final existing = _playlists.map((e) => e.key).toSet();
      final fresh = items.where((e) => !existing.contains(e.key)).toList();
      setState(() {
        _playlists = [..._playlists, ...fresh];
        _page = nextPage;
        _hasMore = items.length >= _pageSize;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || token != _loadToken) return;
      setState(() => _loadingMore = false);
      showAppSnack(context, '加载失败，请稍后重试');
    }
  }

  void _selectSource(String id) {
    if (id == _source) return;
    _source = id;
    _loadCategories();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final sources = app.sources.where((e) => e.category).toList();
    // Sources load asynchronously at app startup; fall back to the first
    // category-capable source once they arrive.
    if (!_bootstrapped && sources.isNotEmpty) {
      _bootstrapped = true;
      if (!sources.any((e) => e.id == _source)) {
        _source = sources.first.id;
        // Defer: starting a load (and its setState) during build would throw.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadCategories();
        });
      }
    }
    final showCategories = _categories.isNotEmpty;
    final headerError = _categoriesError ?? _error;
    return Scaffold(
      bottomNavigationBar: player.hasSong
          ? const SafeArea(top: false, child: MiniPlayer())
          : null,
      appBar: AppBar(
        title: const Text('全部歌单', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ContentFrame(
        maxWidth: kListMaxWidth,
        child: Column(
          children: [
            _sourceBar(sources),
            if (showCategories) _categoryBar(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await _loadCategories();
                },
                child: !showCategories
                    ? _categoriesLoading || _loading
                        ? const LoadingList(count: 8)
                        : EmptyState(
                            icon: Icons.queue_music_rounded,
                            title: '暂无歌单分类',
                            subtitle: headerError,
                            action: FilledButton(
                              onPressed: _loadCategories,
                              child: const Text('重试'),
                            ),
                          )
                    : _loading
                    ? const LoadingList(count: 8)
                    : _error != null
                    ? EmptyState(
                        icon: Icons.cloud_off_rounded,
                        title: '加载失败',
                        subtitle: _error,
                        action: FilledButton(
                          onPressed: _loadPlaylists,
                          child: const Text('重试'),
                        ),
                      )
                    : _playlists.isEmpty
                    ? const EmptyState(
                        icon: Icons.inbox_rounded,
                        title: '该分类下暂无歌单',
                      )
                    : GridView.builder(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount:
                              MediaQuery.sizeOf(context).width >=
                                  AppBreakpoints.desktop
                              ? 2
                              : 1,
                          mainAxisExtent: 92,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                        itemCount:
                            _playlists.length + (_loadingMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == _playlists.length) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Center(
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            );
                          }
                          final playlist = _playlists[index];
                          if (index == _playlists.length - 1 && _hasMore) {
                            _loadMore();
                          }
                          return _PlaylistRow(
                            playlist: playlist,
                            onTap: () => openPlaylist(context, playlist),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sourceBar(List<SourceInfo> sources) {
    if (sources.isEmpty) return const SizedBox.shrink();
    final chips = [for (final source in sources) _sourceChip(source)];
    if (MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop) {
      // No horizontal scrolling on desktop: wrap the chips instead.
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
        child: Wrap(spacing: 8, runSpacing: 6, children: chips),
      );
    }
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, index) => chips[index],
      ),
    );
  }

  Widget _sourceChip(SourceInfo source) {
    final selected = source.id == _source;
    return ChoiceChip(
      label: Text(source.name),
      selected: selected,
      showCheckmark: false,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? context.invertedFill : context.neutral(0.55),
      ),
      selectedColor: AppColors.accent.withValues(alpha: 0.25),
      backgroundColor: context.neutral(0.05),
      side: BorderSide.none,
      onSelected: (_) => _selectSource(source.id),
    );
  }

  Widget _categoryBar() {
    final chips = [for (final category in _categories) _categoryChip(category)];
    if (MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
        child: Wrap(spacing: 8, runSpacing: 6, children: chips),
      );
    }
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, index) => chips[index],
      ),
    );
  }

  Widget _categoryChip(PlaylistCategory category) {
    final selected = category.id == _categoryId;
    return ChoiceChip(
      label: Text(category.name),
      selected: selected,
      showCheckmark: false,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? context.invertedFill : context.neutral(0.55),
      ),
      selectedColor: AppColors.accent.withValues(alpha: 0.25),
      backgroundColor: context.neutral(0.05),
      side: BorderSide.none,
      onSelected: (_) {
        if (category.id == _categoryId) return;
        _categoryId = category.id;
        _loadPlaylists();
      },
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({required this.playlist, this.onTap});

  final Playlist playlist;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cover = app.api.coverUrl(playlist.cover, source: playlist.source);
    return Material(
      color: context.neutral(0.04),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(18),
        hoverColor: context.neutral(0.06),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              CoverArt(
                url: cover,
                size: 70,
                radius: 14,
                seed: playlist.name,
                icon: Icons.queue_music_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (playlist.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        playlist.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: context.neutral(0.4),
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        SourceBadge(
                          name: app.sourceName(playlist.source),
                          dense: true,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _meta(playlist),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: context.neutral(0.34),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: context.neutral(0.25)),
            ],
          ),
        ),
      ),
    );
  }

  String _meta(Playlist p) {
    final parts = <String>[];
    if (p.creator.isNotEmpty) parts.add(p.creator);
    if (p.trackCount > 0) parts.add('${p.trackCount} 首');
    if (p.playCount > 0) {
      parts.add(p.playCount >= 10000
          ? '${(p.playCount / 10000).toStringAsFixed(1)}万播放'
          : '${p.playCount} 播放');
    }
    return parts.join(' · ');
  }
}
