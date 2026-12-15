import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pills.dart';
import '../widgets/song_tile.dart';
import 'collection_page.dart';
import 'library_page.dart' show askCollectionName;

/// 歌单：本地歌单 + 平台推荐 + 分类浏览。
///
/// The hierarchy follows myMusic's playlist page: the user's own playlists come
/// first (they are the thing you came back to), then a source chip row and the
/// platform's recommendations, then the category browser. One chip row per
/// section means "recommended" and "category" can read from different sources
/// without the two fighting over a single selection.
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  static const _pageSize = 30;

  // One source selection drives both the recommendations and the category
  // browser, the same way myMusic's playlist page keeps a single chip row.
  String _source = '';
  List<Playlist> _rec = const [];
  bool _recLoading = false;
  String? _recError;
  int _recToken = 0;

  // Category browser.
  List<PlaylistCategory> _categories = const [];
  String _categoryId = '';
  List<Playlist> _catItems = const [];
  int _catPage = 1;
  bool _hasMore = false;
  bool _catLoading = false;
  bool _catLoadingMore = false;
  String? _catError;
  int _catToken = 0;

  bool _bootstrapped = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureSources();
  }

  /// Sources arrive asynchronously, so pick defaults the first time the app
  /// knows which sources exist: the user's own source order first.
  void _ensureSources() {
    if (_bootstrapped) return;
    final app = context.read<AppState>();
    final sources = _pageSources(app);
    if (sources.isEmpty) return;
    _bootstrapped = true;
    _source = sources.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadAll();
    });
  }

  /// Every source that can fill at least one of the two online sections.
  List<SourceInfo> _pageSources(AppState app) =>
      _orderedSources(app, (s) => s.recommend || s.category);

  List<SourceInfo> _orderedSources(AppState app, bool Function(SourceInfo) keep) {
    final ordered = <SourceInfo>[];
    void add(SourceInfo? info) {
      if (info == null || !keep(info)) return;
      if (ordered.any((e) => e.id == info.id)) return;
      ordered.add(info);
    }

    for (final id in app.defaultSources) {
      add(app.sourceInfo(id));
    }
    for (final info in app.sources) {
      add(info);
    }
    return ordered;
  }

  Future<void> _loadAll() async {
    final app = context.read<AppState>();
    final info = app.sourceInfo(_source);
    if (info == null) return;
    if (info.recommend) {
      _loadRecommend();
    } else {
      setState(() => _rec = const []);
    }
    if (info.category) {
      _loadCategories();
    } else {
      setState(() {
        _categories = const [];
        _catItems = const [];
        _hasMore = false;
        _catLoading = false;
        _catError = null;
      });
    }
  }

  Future<void> _loadRecommend({bool force = false}) async {
    if (_source.isEmpty) return;
    if (_recLoading && !force) return;
    final api = context.read<ApiClient>();
    final token = ++_recToken;
    setState(() {
      _recLoading = true;
      _recError = null;
      _rec = const [];
    });
    try {
      final items = await api.recommend(_source);
      if (!mounted || token != _recToken) return;
      setState(() {
        _rec = items;
        _recLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _recToken) return;
      setState(() {
        _recLoading = false;
        _recError = error is ApiException ? error.message : '$error';
      });
    }
  }

  Future<void> _loadCategories() async {
    if (_source.isEmpty) return;
    final api = context.read<ApiClient>();
    final token = ++_catToken;
    setState(() {
      _categories = const [];
      _catItems = const [];
      _categoryId = '';
      _catError = null;
      _catLoading = true;
      _hasMore = false;
    });
    try {
      final groups = await api.categories(sources: [_source]);
      if (!mounted || token != _catToken) return;
      final group = groups.firstWhere(
        (e) => e.source == _source,
        orElse: () => const CategoryGroup(source: '', name: ''),
      );
      setState(() {
        _categories = group.categories;
        _categoryId = group.categories.isNotEmpty ? group.categories.first.id : '';
        _catLoading = false;
        if (group.categories.isEmpty) {
          _catError = group.error.isEmpty ? null : group.error;
        }
      });
      if (group.categories.isNotEmpty) await _loadCategoryItems();
    } catch (error) {
      if (!mounted || token != _catToken) return;
      setState(() {
        _catLoading = false;
        _catError = error is ApiException ? error.message : '$error';
      });
    }
  }

  Future<void> _loadCategoryItems() async {
    if (_categories.isEmpty) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final categoryId = _categoryId;
    final token = ++_catToken;
    setState(() {
      _catLoading = true;
      _catError = null;
      _catItems = const [];
      _hasMore = false;
    });
    try {
      final items = await api.categoryPlaylists(
        source,
        categoryId,
        page: 1,
        limit: _pageSize,
      );
      if (!mounted || token != _catToken) return;
      setState(() {
        _catItems = items;
        _catPage = 1;
        _hasMore = items.length >= _pageSize;
        _catLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _catToken) return;
      setState(() {
        _catLoading = false;
        _catError = error is ApiException ? error.message : '$error';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_catLoading || _catLoadingMore || !_hasMore) return;
    final api = context.read<ApiClient>();
    final token = _catToken;
    final next = _catPage + 1;
    setState(() => _catLoadingMore = true);
    try {
      final items = await api.categoryPlaylists(
        _source,
        _categoryId,
        page: next,
        limit: _pageSize,
      );
      if (!mounted || token != _catToken) return;
      final seen = _catItems.map((e) => e.key).toSet();
      setState(() {
        _catItems = [..._catItems, ...items.where((e) => !seen.contains(e.key))];
        _catPage = next;
        _hasMore = items.length >= _pageSize;
        _catLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || token != _catToken) return;
      setState(() => _catLoadingMore = false);
      showAppSnack(context, '加载失败，请稍后重试');
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      if (_source.isNotEmpty) _loadRecommend(force: true),
      if (_source.isNotEmpty) _loadCategories(),
    ]);
  }

  Future<void> _createCollection() async {
    final app = context.read<AppState>();
    final name = await askCollectionName(context);
    if (name == null || name.trim().isEmpty) return;
    await app.createCollection(name.trim());
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    _ensureSources();
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 560;
    final horizontal = phone ? 16.0 : 24.0;

    final collections = app.collections;
    final onlineSources = _pageSources(app);
    // Twelve is two rows on a wide window; more would bury 分类浏览 below the
    // fold, and platform "recommended" lists run to 30+ items.
    final recommend = _rec.take(12).toList();
    final favoriteCount = app.favorites?.songs.length ?? 0;

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, phone ? 12 : 18, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _Head(
            title: '我的歌单',
            subtitle: collections.isEmpty
                ? '还没有歌单，新建一个开始收藏'
                : [
                    '${collections.length} 个歌单',
                    if (favoriteCount > 0) '$favoriteCount 首喜欢',
                  ].join(' · '),
            action: '新建歌单',
            onAction: _createCollection,
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _CollectionStrip(
            collections: collections,
            onOpen: (collection) => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => CollectionPage(id: collection.id)),
            ),
            onCreate: _createCollection,
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _Head(
            title: '推荐歌单',
            subtitle: _source.isEmpty
                ? null
                : '${app.sourceName(_source)} · 按热度与口味挑选',
          ),
        ),
      ),
      if (onlineSources.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 12),
          sliver: SliverToBoxAdapter(
            child: PillRow(
              items: [for (final s in onlineSources) PillItem(s.id, s.name)],
              selected: _source,
              onSelect: (id) {
                if (id == _source) return;
                setState(() => _source = id);
                _loadAll();
              },
            ),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _recLoading
              ? const SizedBox(height: 220, child: LoadingList(count: 4))
              : _recError != null
              ? Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: '推荐歌单没有加载出来',
                    subtitle: _recError,
                    action: FilledButton(
                      onPressed: () => _loadRecommend(force: true),
                      child: const Text('重试'),
                    ),
                  ),
                )
              : _rec.isEmpty
              ? const Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: EmptyState(
                  icon: Icons.queue_music_rounded,
                  title: '这个音源暂时没有推荐歌单',
                ))
              : _PlaylistGrid(
                  playlists: recommend,
                  minCardWidth: phone ? 140 : 168,
                  onOpen: (playlist) => openPlaylist(context, playlist),
                ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 28, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _Head(
            title: '分类浏览',
            subtitle: _source.isEmpty
                ? null
                : '${app.sourceName(_source)} · 按心情和场景找歌单',
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 12),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_categories.isNotEmpty)
                PillRow(
                  items: [for (final c in _categories) PillItem(c.id, c.name)],
                  selected: _categoryId,
                  onSelect: (id) {
                    if (id == _categoryId) return;
                    setState(() => _categoryId = id);
                    _loadCategoryItems();
                  },
                ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
        sliver: SliverToBoxAdapter(
          child: _catLoading
              ? const SizedBox(height: 220, child: LoadingList(count: 4))
              : _catError != null
              ? Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: '歌单没有加载出来',
                    subtitle: _catError,
                    action: FilledButton(
                      onPressed: _loadCategories,
                      child: const Text('重试'),
                    ),
                  ),
                )
              : _catItems.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: EmptyState(
                    icon: Icons.inbox_rounded,
                    title: (app.sourceInfo(_source)?.category ?? false)
                        ? '该分类下暂无歌单'
                        : '这个音源没有提供歌单分类',
                    subtitle: (app.sourceInfo(_source)?.category ?? false)
                        ? null
                        : '换一个音源再试，推荐歌单不受影响。',
                  ),
                )
              : Column(
                  children: [
                    _PlaylistGrid(
                      playlists: _catItems,
                      minCardWidth: phone ? 140 : 168,
                      onOpen: (playlist) => openPlaylist(context, playlist),
                    ),
                    if (_hasMore)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Center(
                          child: OutlinedButton(
                            onPressed: _catLoadingMore ? null : _loadMore,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              side: BorderSide(color: context.subtleBorder),
                              foregroundColor: context.neutral(0.7),
                            ),
                            child: _catLoadingMore
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Text('加载更多'),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 32)),
    ];

    return ContentFrame(
      maxWidth: 1200,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: slivers,
        ),
      ),
    );
  }
}

/// Section heading: 17px title, one line of context, one text action.
class _Head extends StatelessWidget {
  const _Head({
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
  });

  final String title;
  final String? subtitle;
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
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
                  ),
                ],
              ],
            ),
          ),
          if (action != null)
            TextButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(action!),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }
}

/// The user's own playlists as a wrapping card grid: at most six plus a create
/// tile, so the section never pushes the online half of the page away.
class _CollectionStrip extends StatelessWidget {
  const _CollectionStrip({
    required this.collections,
    required this.onOpen,
    required this.onCreate,
  });

  final List<Collection> collections;
  final ValueChanged<Collection> onOpen;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final shown = collections.take(6).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 900
            ? 7
            : width >= 640
            ? 6
            : width >= 420
            ? 4
            : 3;
        const spacing = 14.0;
        final cardWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: 16,
          children: [
            for (final collection in shown)
              CollectionCard(
                collection: collection,
                width: cardWidth,
                onTap: () => onOpen(collection),
              ),
            if (shown.length < columns * 2)
              SizedBox(
                width: cardWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Material(
                          color: context.subtleFill,
                          child: InkWell(
                            onTap: onCreate,
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border.all(color: context.subtleBorder),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.add_rounded,
                                    size: 26,
                                    color: context.neutral(0.45),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '新建歌单',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: context.neutral(0.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '把喜欢的歌收进来',
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: context.neutral(0.32),
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A responsive cover grid for online playlists. Card width drives the column
/// count, so the same widget works in a 300dp phone column and a 1200dp window.
class _PlaylistGrid extends StatelessWidget {
  const _PlaylistGrid({
    required this.playlists,
    required this.minCardWidth,
    required this.onOpen,
  });

  final List<Playlist> playlists;
  final double minCardWidth;
  final ValueChanged<Playlist> onOpen;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 14.0;
        final width = constraints.maxWidth;
        var columns = (width / minCardWidth).floor();
        if (columns < 2) columns = 2;
        if (columns > 7) columns = 7;
        final cardWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: 18,
          children: [
            for (final playlist in playlists)
              PlaylistCard(
                playlist: playlist,
                width: cardWidth,
                onTap: () => onOpen(playlist),
              ),
          ],
        );
      },
    );
  }
}
