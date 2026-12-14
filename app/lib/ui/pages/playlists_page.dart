import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/page_scaffold.dart';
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
    return PageScaffold(
      title: '全部歌单',
      subtitle: _playlists.isEmpty
          ? null
          : '${app.sourceName(_source)} · '
                '${_playlists.length}${_hasMore ? '+' : ''} 个歌单',
      toolbar: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final source in sources)
                PagePill(
                  label: source.name,
                  selected: source.id == _source,
                  onTap: () => _selectSource(source.id),
                ),
            ],
          ),
          if (showCategories) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final category in _categories)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: PagePill(
                        label: category.name,
                        selected: category.id == _categoryId,
                        onTap: () {
                          if (category.id == _categoryId) return;
                          _categoryId = category.id;
                          _loadPlaylists();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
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
            : LayoutBuilder(
                builder: (context, constraints) => GridView.builder(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    // Two cards need room for a full playlist name; the queue
                    // dock usually takes it away.
                    crossAxisCount: constraints.maxWidth >= 760 ? 2 : 1,
                    mainAxisExtent: 76,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: _playlists.length + (_loadingMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _playlists.length) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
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
                seed: playlist.name,
                icon: Icons.queue_music_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.name,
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
                        app.sourceName(playlist.source),
                        if (_meta(playlist).isNotEmpty) _meta(playlist),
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
