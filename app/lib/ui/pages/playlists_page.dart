import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/failure_text.dart';
import '../widgets/pills.dart';
import '../widgets/song_tile.dart';
import 'collection_page.dart';
import 'library_page.dart' show askCollectionName;

/// How the online half of the page is browsed. myMusic splits 推荐 and 分类 into
/// two modes of one page instead of stacking them, so neither section buries
/// the other and the source chip row only has to be answered once.
enum _Browse { recommend, category }

/// Virtual source id: browse every platform's categories at once.
const _allSources = 'all';
const _pageSize = 30;

/// 歌单：本地歌单 + 平台推荐 + 分类浏览。
///
/// The user's own playlists stay at the top (they are what you came back to).
/// Below them one source chip row and a mode toggle drive either the
/// "editor's picks" feed or the category browser. Picking 全部音源 merges every
/// platform's categories by group + name, then shows each platform's own
/// playlists in its own section with its own paging.
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  final _scroll = ScrollController();

  String _source = '';
  _Browse _mode = _Browse.recommend;

  // Recommendations.
  List<Playlist> _rec = const [];
  bool _recLoading = false;
  String? _recError;
  int _recToken = 0;
  int _recOffset = 0;

  // Category browser for a single source.
  List<PlaylistCategory> _categories = const [];
  String _group = '全部';
  bool _catsExpanded = false;
  String _categoryId = '';
  List<Playlist> _catItems = const [];
  int _catPage = 1;
  bool _hasMore = false;
  bool _catLoading = false;
  bool _catLoadingMore = false;
  String? _catError;
  String? _moreError;
  int _catToken = 0;

  // Category browser across every source.
  bool _aggLoading = false;
  String? _aggError;
  Map<String, String> _aggSourceErrors = const {};
  List<_AggCategory> _aggCats = const [];
  String _aggGroup = '全部';
  bool _aggExpanded = false;
  String? _aggSelected;
  final Map<String, _AggSource> _aggStates = {};

  bool _bootstrapped = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureBootstrapped();
  }

  void _ensureBootstrapped() {
    if (_bootstrapped) return;
    final app = context.read<AppState>();
    final sources = _orderedSources(app, (s) => s.recommend || s.category);
    if (sources.isEmpty) return;
    _bootstrapped = true;
    _source = sources.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadCurrent();
    });
  }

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
    for (final info in app.enabledSources) {
      add(info);
    }
    return ordered;
  }

  /// Scroll near the bottom of the category grid appends the next page, the way
  /// myMusic never makes the user press "load more" on a phone.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_mode != _Browse.category) return;
    if (_source == _allSources) return;
    if (_scroll.position.extentAfter > 600) return;
    _loadMore();
  }

  Future<void> _loadCurrent() async {
    if (!mounted) return;
    if (_source == _allSources) {
      if (_mode == _Browse.category) await _loadAggregateCategories();
      return;
    }
    final app = context.read<AppState>();
    final info = app.sourceInfo(_source);
    if (info == null) return;
    if (_mode == _Browse.recommend) {
      if (info.recommend) {
        await _loadRecommend();
      } else {
        setState(() {
          _rec = const [];
          _recError = null;
          _recLoading = false;
        });
      }
    } else {
      if (info.category) {
        await _loadCategories();
      } else {
        setState(() {
          _categories = const [];
          _categoryId = '';
          _catItems = const [];
          _catError = null;
          _catLoading = false;
          _hasMore = false;
        });
      }
    }
  }

  void _selectSource(String id) {
    if (id == _source) return;
    setState(() {
      _source = id;
      _rec = const [];
      _recError = null;
      _recOffset = 0;
      _categories = const [];
      _group = '全部';
      _catsExpanded = false;
      _categoryId = '';
      _catItems = const [];
      _catError = null;
      _moreError = null;
      _hasMore = false;
      _aggCats = const [];
      _aggSelected = null;
      _aggError = null;
      _aggSourceErrors = const {};
      _aggGroup = '全部';
      _aggExpanded = false;
      _aggStates.clear();
    });
    _loadCurrent();
  }

  void _selectMode(_Browse mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    final ready = mode == _Browse.recommend
        ? _rec.isNotEmpty
        : _source == _allSources
        ? _aggCats.isNotEmpty
        : _categories.isNotEmpty;
    if (!ready) _loadCurrent();
  }

  // ---------------------------------------------------------------- recommend

  Future<void> _loadRecommend() async {
    if (_source.isEmpty || _source == _allSources) return;
    final api = context.read<ApiClient>();
    final token = ++_recToken;
    setState(() {
      _recLoading = true;
      _recError = null;
      _rec = const [];
      _recOffset = 0;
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
        _recError = friendlyFailure(error);
      });
    }
  }

  /// One banner plus a grid, sliced from the loaded list so 换一批 is instant.
  List<Playlist> get _recWindow {
    final all = _rec;
    if (all.isEmpty) return const [];
    final start = _recOffset % all.length;
    final count = all.length < 25 ? all.length : 25;
    return [for (var i = 0; i < count; i++) all[(start + i) % all.length]];
  }

  void _shuffleRec() {
    if (_rec.length < 2) return;
    setState(() => _recOffset = (_recOffset + 25) % _rec.length);
  }

  // --------------------------------------------------------------- categories

  Future<void> _loadCategories() async {
    if (_source.isEmpty || _source == _allSources) return;
    final api = context.read<ApiClient>();
    final token = ++_catToken;
    setState(() {
      _categories = const [];
      _catItems = const [];
      _categoryId = '';
      _group = '全部';
      _catsExpanded = false;
      _catError = null;
      _moreError = null;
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
      final first = group.categories.isEmpty ? '' : group.categories.first.id;
      setState(() {
        _categories = group.categories;
        _categoryId = first;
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
        _catError = friendlyFailure(error);
      });
    }
  }

  List<String> get _catGroups => [
    '全部',
    ...{
      for (final c in _categories)
        if (c.group.trim().isNotEmpty && c.group.trim() != '全部') c.group.trim(),
    },
  ];

  List<PlaylistCategory> get _visibleCats => [
    for (final c in _categories)
      if (_group == '全部' || c.group.trim() == _group || c.group.trim().isEmpty) c,
  ];

  Future<void> _loadCategoryItems() async {
    // An empty id is the platform's own "全部" bucket, not a missing category.
    if (_categories.isEmpty) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final categoryId = _categoryId;
    final token = ++_catToken;
    setState(() {
      _catLoading = true;
      _catError = null;
      _moreError = null;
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
        _catError = friendlyFailure(error);
      });
    }
  }

  Future<void> _loadMore() async {
    if (_source == _allSources) return;
    if (_catLoading || _catLoadingMore || !_hasMore || _moreError != null) return;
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
    } catch (error) {
      if (!mounted || token != _catToken) return;
      setState(() {
        _catLoadingMore = false;
        _moreError = friendlyFailure(error);
      });
    }
  }

  // ---------------------------------------------------------- all sources

  Future<void> _loadAggregateCategories() async {
    final app = context.read<AppState>();
    final sources = _orderedSources(app, (s) => s.category);
    setState(() {
      _aggLoading = true;
      _aggError = null;
      _aggSourceErrors = const {};
      _aggCats = const [];
      _aggSelected = null;
      _aggStates.clear();
    });
    final groups = <CategoryGroup>[];
    final errors = <String, String>{};
    await Future.wait(
      sources.map((info) async {
        try {
          final result = await app.api.categories(sources: [info.id]);
          final match = result.where((g) => g.source == info.id).toList();
          final group = match.isEmpty
              ? const CategoryGroup(source: '', name: '')
              : match.first;
          if (group.categories.isEmpty) {
            if (group.error.isNotEmpty) errors[info.id] = group.error;
            return;
          }
          groups.add(
            CategoryGroup(
              source: info.id,
              name: info.name,
              categories: group.categories,
              error: group.error,
            ),
          );
        } catch (error) {
          errors[info.id] = friendlyFailure(error);
        }
      }),
    );
    if (!mounted) return;
    setState(() {
      _aggLoading = false;
      _aggCats = _aggregateCategories(groups);
      _aggSourceErrors = errors;
      _aggGroup = '全部';
      _aggExpanded = false;
      _aggError = (_aggCats.isEmpty && errors.isEmpty) ? '这些音源都没有提供歌单分类' : null;
    });
  }

  List<String> get _aggGroups => [
    '全部',
    ...{for (final c in _aggCats) c.group},
  ];

  List<_AggCategory> get _visibleAggCats => [
    for (final c in _aggCats)
      if (_aggGroup == '全部' || c.group == _aggGroup) c,
  ];

  _AggCategory? get _selectedAggCategory {
    final key = _aggSelected;
    if (key == null) return null;
    for (final c in _aggCats) {
      if (c.key == key) return c;
    }
    return null;
  }

  void _selectAggCategory(_AggCategory category) {
    setState(() {
      _aggSelected = category.key;
      _aggStates.clear();
    });
    for (final branch in category.branches) {
      _loadAggregateSource(category, branch);
    }
  }

  Future<void> _loadAggregateSource(
    _AggCategory category,
    _AggBranch branch, {
    bool more = false,
  }) async {
    final api = context.read<ApiClient>();
    final current = _aggStates[branch.source] ?? const _AggSource();
    if (current.loading) return;
    final next = more ? current.page + 1 : 1;
    setState(() {
      _aggStates[branch.source] = _AggSource(
        items: current.items,
        page: current.page,
        hasMore: current.hasMore,
        loading: true,
      );
    });
    try {
      final items = await api.categoryPlaylists(
        branch.source,
        branch.categoryId,
        page: next,
        limit: _pageSize,
      );
      if (!mounted || _aggSelected != category.key) return;
      final base = _aggStates[branch.source] ?? const _AggSource();
      final seen = base.items.map((e) => e.key).toSet();
      setState(() {
        _aggStates[branch.source] = _AggSource(
          items: [
            ...base.items,
            ...items.where((e) => !seen.contains(e.key)),
          ],
          page: next,
          hasMore: items.length >= _pageSize,
        );
      });
    } catch (error) {
      if (!mounted || _aggSelected != category.key) return;
      final base = _aggStates[branch.source] ?? const _AggSource();
      setState(() {
        _aggStates[branch.source] = _AggSource(
          items: base.items,
          page: base.page,
          hasMore: base.hasMore,
          error: friendlyFailure(error),
        );
      });
    }
  }

  // ------------------------------------------------------------------ actions

  Future<void> _refresh() async {
    if (_source.isEmpty) return;
    if (_source == _allSources) {
      await _loadAggregateCategories();
      return;
    }
    await _loadCurrent();
  }

  Future<void> _createCollection() async {
    final app = context.read<AppState>();
    final name = await askCollectionName(context);
    if (name == null || name.trim().isEmpty) return;
    await app.createCollection(name.trim());
  }

  // -------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    _ensureBootstrapped();
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 560;
    final horizontal = phone ? 16.0 : 24.0;
    final onlineSources = _orderedSources(app, (s) => s.recommend || s.category);
    final collections = app.collections;
    final favoriteCount = app.favorites?.songs.length ?? 0;
    // A phone heading is a single column, so the switch rides the title. On a
    // wide window the title sits far left and the switch would drift far away
    // from the chips it filters, so there it goes back on the chip row.
    final inlineToggle = width < 720;
    final toggle = _ModeToggle(mode: _mode, onSelect: _selectMode);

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
      // With no collections yet the heading already says so and offers 新建歌单,
      // so an empty grid of one placeholder tile is pure noise above the fold.
      if (collections.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          sliver: SliverToBoxAdapter(
            child: _CollectionStrip(
              collections: collections,
              onOpen: (collection) => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CollectionPage(id: collection.id),
                ),
              ),
              onCreate: _createCollection,
            ),
          ),
        ),
      if (onlineSources.isNotEmpty) ...[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 0),
          sliver: SliverToBoxAdapter(
            // The mode switch rides the heading instead of taking a 34px row
            // of its own; myMusic puts it top right of the content for the
            // same reason, and on a phone that row was a third of the screen.
            child: _Head(
              title: '发现歌单',
              subtitle: _sourceSubtitle(app),
              trailing: inlineToggle
                  ? Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: toggle,
                    )
                  : null,
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: inlineToggle
                  ? _sourcePills(onlineSources)
                  : Row(
                      children: [
                        Expanded(child: _sourcePills(onlineSources)),
                        const SizedBox(width: 16),
                        toggle,
                      ],
                    ),
            ),
          ),
        ),
        ..._contentSlivers(app, phone: phone, horizontal: horizontal),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 36)),
    ];

    return ContentFrame(
      maxWidth: 1200,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: slivers,
        ),
      ),
    );
  }

  String _sourceSubtitle(AppState app) {
    if (_source == _allSources) {
      return _mode == _Browse.category ? '全部音源 · 按分类统一浏览' : '全部音源 · 推荐歌单按平台提供';
    }
    final name = app.sourceName(_source);
    return _mode == _Browse.recommend ? '$name · 按热度与口味挑选' : '$name · 按心情和场景找歌单';
  }

  Widget _sourcePills(List<SourceInfo> sources) {
    return PillRow(
      items: [
        const PillItem(_allSources, '全部音源'),
        for (final s in sources) PillItem(s.id, s.name),
      ],
      selected: _source,
      onSelect: _selectSource,
    );
  }

  List<Widget> _contentSlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    if (_source == _allSources) {
      return _mode == _Browse.recommend
          ? _allSourceRecommendSlivers(app, phone: phone, horizontal: horizontal)
          : _aggregateSlivers(app, phone: phone, horizontal: horizontal);
    }
    return _mode == _Browse.recommend
        ? _recommendSlivers(app, phone: phone, horizontal: horizontal)
        : _categorySlivers(app, phone: phone, horizontal: horizontal);
  }

  Widget _block(Widget child, double horizontal, {double top = 16}) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, 0),
      sliver: SliverToBoxAdapter(child: child),
    );
  }

  // ------------------------------------------------------------- recommend

  List<Widget> _recommendSlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    if (_recLoading) {
      return [
        _block(
          const SizedBox(height: 220, child: LoadingList(count: 4)),
          horizontal,
          top: 20,
        ),
      ];
    }
    if (_recError != null) {
      return [
        _block(
          _ErrorBlock(
            title: '推荐歌单没有加载出来',
            message: '${app.sourceName(_source)}：$_recError',
            onRetry: _loadRecommend,
            action: _otherSource(app),
          ),
          horizontal,
          top: 20,
        ),
      ];
    }
    final window = _recWindow;
    if (window.isEmpty) {
      return [
        _block(
          EmptyState(
            icon: Icons.auto_awesome_rounded,
            title: '这个平台暂时没有推荐歌单',
            subtitle: '换一个音源，或到分类里自己找。',
            action: FilledButton(
              onPressed: _loadRecommend,
              child: const Text('刷新'),
            ),
          ),
          horizontal,
          top: 20,
        ),
      ];
    }
    final lead = window.first;
    final rest = window.skip(1).toList();
    return [
      _block(
        _Head(
          title: '编辑推荐',
          subtitle: '按播放热度挑选，换一批即可刷新',
          icon: Icons.refresh_rounded,
          action: '换一批',
          onAction: _shuffleRec,
        ),
        horizontal,
        top: 22,
      ),
      _block(
        _FeaturePlaylist(
          playlist: lead,
          height: phone ? 172 : 208,
          onTap: () => openPlaylist(context, lead),
        ),
        horizontal,
        top: 0,
      ),
      if (rest.isNotEmpty) ...[
        _block(const _Head(title: '为你推荐'), horizontal, top: 24),
        _block(
          _PlaylistGrid(
            playlists: rest,
            minCardWidth: phone ? 130 : 168,
            onOpen: (playlist) => openPlaylist(context, playlist),
          ),
          horizontal,
          top: 0,
        ),
      ],
    ];
  }

  // -------------------------------------------------------------- category

  List<Widget> _categorySlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    final info = app.sourceInfo(_source);
    if (_catLoading && _categories.isEmpty) {
      return [
        _block(
          const SizedBox(height: 240, child: LoadingList(count: 4)),
          horizontal,
          top: 20,
        ),
      ];
    }
    if (_categories.isEmpty) {
      return [
        _block(
          _ErrorBlock(
            title: (info?.category ?? false)
                ? '分类列表没有加载出来'
                : '这个音源没有提供歌单分类',
            message: (info?.category ?? false)
                ? _catError
                : '换一个音源再试，推荐歌单不受影响。',
            onRetry: (info?.category ?? false) ? _loadCategories : null,
            action: _otherSource(app),
          ),
          horizontal,
          top: 20,
        ),
      ];
    }

    final groups = _catGroups;
    final visible = _visibleCats;
    final limit = phone ? 12 : 24;
    final shown = _catsExpanded ? visible : visible.take(limit).toList();
    final hidden = visible.length - shown.length;
    final selected = _categories.where((c) => c.id == _categoryId).toList();
    final count = selected.isEmpty ? 0 : selected.first.count;
    final selectedName = selected.isEmpty ? '全部歌单' : selected.first.name;

    return [
      if (groups.length > 1)
        _block(
          // "全部 / 主题 / 风格" and the category chips below are two different
          // axes and looked identical; a one-word label says which is which.
          Row(
            children: [
              Text(
                '分组',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: context.neutral(0.36),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: PillRow(
                  items: [for (final group in groups) PillItem(group, group)],
                  selected: _group,
                  onSelect: (group) {
                    if (group == _group) return;
                    setState(() {
                      _group = group;
                      _catsExpanded = false;
                    });
                  },
                ),
              ),
            ],
          ),
          horizontal,
          top: 18,
        ),
      _block(
        PillWrap(
          items: [
            for (final c in shown)
              PillItem(c.id, c.name == '全部' ? '全部歌单' : c.name),
          ],
          selected: _categoryId,
          onSelect: (id) {
            if (id == _categoryId) return;
            setState(() => _categoryId = id);
            _loadCategoryItems();
          },
          trailing: hidden > 0 || _catsExpanded
              ? _ChipTextAction(
                  label: _catsExpanded ? '收起' : '更多 $hidden 个',
                  onTap: () => setState(() => _catsExpanded = !_catsExpanded),
                )
              : null,
        ),
        horizontal,
        top: 16,
      ),
      _block(
        _Head(
          title: selectedName,
          subtitle: count > 0 ? '共 $count 个歌单' : null,
        ),
        horizontal,
        top: 22,
      ),
      if (_catLoading)
        _block(
          const SizedBox(height: 220, child: LoadingList(count: 4)),
          horizontal,
          top: 0,
        )
      else if (_catError != null)
        _block(
          _ErrorBlock(
            title: '这个分类没有加载出来',
            message: _catError,
            onRetry: _loadCategoryItems,
          ),
          horizontal,
          top: 8,
        )
      else if (_catItems.isEmpty)
        _block(
          const EmptyState(
            icon: Icons.category_rounded,
            title: '这个分类下还没有歌单',
            subtitle: '换一个分类看看。',
          ),
          horizontal,
          top: 8,
        )
      else ...[
        _block(
          _PlaylistGrid(
            playlists: _catItems,
            minCardWidth: phone ? 130 : 168,
            onOpen: (playlist) => openPlaylist(context, playlist),
          ),
          horizontal,
          top: 0,
        ),
        _block(
          _PagingFooter(
            loading: _catLoadingMore,
            loadingLabel: '正在加载第 ${_catPage + 1} 页',
            error: _moreError,
            onRetry: _loadMore,
            end: !_hasMore,
          ),
          horizontal,
          top: 14,
        ),
      ],
    ];
  }

  // ------------------------------------------------------------ all sources

  List<Widget> _allSourceRecommendSlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    final sources = _orderedSources(app, (s) => s.recommend || s.category);
    final first = sources.isEmpty ? null : sources.first;
    return [
      _block(
        EmptyState(
          icon: Icons.queue_music_rounded,
          title: '推荐歌单按平台提供',
          subtitle: '选一个平台看它的推荐；全部音源下可以按分类浏览。',
          action: first == null
              ? null
              : FilledButton(
                  onPressed: () => _selectSource(first.id),
                  child: Text('选择${first.name}'),
                ),
        ),
        horizontal,
        top: 24,
      ),
    ];
  }

  List<Widget> _aggregateSlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    if (_aggLoading && _aggCats.isEmpty) {
      return [
        _block(
          const SizedBox(height: 240, child: LoadingList(count: 4)),
          horizontal,
          top: 20,
        ),
      ];
    }
    if (_aggCats.isEmpty) {
      return [
        _block(
          _ErrorBlock(
            title: _aggError ?? '暂时没有可浏览的分类',
            message: _aggSourceErrors.isEmpty
                ? '稍后刷新，或换一个音源。'
                : _aggSourceErrors.entries
                      .map((e) => '${app.sourceName(e.key)}：${e.value}')
                      .join('\n'),
            onRetry: _loadAggregateCategories,
          ),
          horizontal,
          top: 20,
        ),
      ];
    }

    final groups = _aggGroups;
    final visible = _visibleAggCats;
    final limit = phone ? 12 : 28;
    final shown = _aggExpanded ? visible : visible.take(limit).toList();
    final hidden = visible.length - shown.length;
    final selected = _selectedAggCategory;

    final slivers = <Widget>[
      if (groups.length > 1)
        _block(
          PillRow(
            items: [for (final group in groups) PillItem(group, group)],
            selected: _aggGroup,
            onSelect: (group) {
              if (group == _aggGroup) return;
              setState(() {
                _aggGroup = group;
                _aggExpanded = false;
              });
            },
          ),
          horizontal,
          top: 18,
        ),
      _block(
        PillWrap(
          items: [
            for (final c in shown)
              PillItem(
                c.key,
                c.branches.length > 1 ? '${c.name} · ${c.branches.length}' : c.name,
              ),
          ],
          selected: _aggSelected ?? '',
          onSelect: (key) {
            for (final c in _aggCats) {
              if (c.key == key) {
                _selectAggCategory(c);
                return;
              }
            }
          },
          trailing: hidden > 0 || _aggExpanded
              ? _ChipTextAction(
                  label: _aggExpanded ? '收起' : '更多 $hidden 个',
                  onTap: () => setState(() => _aggExpanded = !_aggExpanded),
                )
              : null,
        ),
        horizontal,
        top: 16,
      ),
      if (_aggSourceErrors.isNotEmpty)
        _block(
          _ErrorBlock(
            title: '部分音源的分类没有加载出来',
            message: _aggSourceErrors.entries
                .map((e) => '${app.sourceName(e.key)}：${e.value}')
                .join('\n'),
            onRetry: _loadAggregateCategories,
          ),
          horizontal,
          top: 14,
        ),
    ];

    if (selected == null) {
      slivers.add(
        _block(
          const EmptyState(
            icon: Icons.category_rounded,
            title: '选择一个分类',
            subtitle: '点上方分类，按平台查看各自的原生歌单。',
          ),
          horizontal,
          top: 22,
        ),
      );
      return slivers;
    }

    slivers.add(
      _block(
        _Head(
          title: selected.name,
          subtitle: '各平台歌单',
          action: '返回分类',
          icon: Icons.arrow_back_rounded,
          onAction: () => setState(() => _aggSelected = null),
        ),
        horizontal,
        top: 22,
      ),
    );

    for (final branch in selected.branches) {
      final state = _aggStates[branch.source] ?? const _AggSource();
      slivers.add(
        _block(
          _SourceSectionHead(
            name: app.sourceName(branch.source),
            count: branch.count,
          ),
          horizontal,
          top: 12,
        ),
      );
      if (state.error != null) {
        slivers.add(
          _block(
            _ErrorBlock(
              title: '${app.sourceName(branch.source)} 的歌单没有加载出来',
              message: state.error,
              onRetry: () => _loadAggregateSource(selected, branch),
            ),
            horizontal,
            top: 6,
          ),
        );
        continue;
      }
      if (state.items.isEmpty) {
        slivers.add(
          _block(
            state.loading
                ? const SizedBox(height: 160, child: LoadingList(count: 3))
                : Text(
                    '这个平台在这个分类下还没有歌单',
                    style: TextStyle(fontSize: 12, color: context.neutral(0.4)),
                  ),
            horizontal,
            top: 6,
          ),
        );
        continue;
      }
      slivers.add(
        _block(
          _PlaylistGrid(
            playlists: state.items,
            minCardWidth: phone ? 130 : 168,
            onOpen: (playlist) => openPlaylist(context, playlist),
          ),
          horizontal,
          top: 0,
        ),
      );
      if (state.hasMore || state.loading) {
        slivers.add(
          _block(
            Center(
              child: TextButton(
                onPressed: state.loading
                    ? null
                    : () => _loadAggregateSource(selected, branch, more: true),
                child: Text(
                  state.loading ? '正在加载…' : '加载更多 ${app.sourceName(branch.source)} 歌单',
                ),
              ),
            ),
            horizontal,
            top: 6,
          ),
        );
      }
    }
    return slivers;
  }

  /// "换成 QQ 音乐" — offered next to every error when another source exists.
  FilledButton? _otherSource(AppState app) {
    final sources = _orderedSources(app, (s) => s.recommend || s.category);
    final other = sources.where((s) => s.id != _source).toList();
    if (other.isEmpty) return null;
    return FilledButton(
      onPressed: () => _selectSource(other.first.id),
      child: Text('换成${other.first.name}'),
    );
  }
}

// ---------------------------------------------------------------- aggregation

class _AggBranch {
  const _AggBranch({
    required this.source,
    required this.categoryId,
    required this.count,
  });

  final String source;
  final String categoryId;
  final int count;
}

class _AggCategory {
  const _AggCategory({
    required this.key,
    required this.name,
    required this.group,
    required this.branches,
  });

  final String key;
  final String name;
  final String group;
  final List<_AggBranch> branches;
}

class _AggSource {
  const _AggSource({
    this.items = const [],
    this.page = 1,
    this.hasMore = false,
    this.loading = false,
    this.error,
  });

  final List<Playlist> items;
  final int page;
  final bool hasMore;
  final bool loading;
  final String? error;
}

/// Platforms spell the same grouping differently; only these known aliases are
/// merged. Anything else keeps its own group so 心情 and 场景 never mix.
const _groupAliases = {
  '风格': '曲风',
  '音乐风格': '曲风',
  '曲风流派': '曲风',
  'genre': '曲风',
  '语言': '语种',
};

String _normalizeGroup(String group) {
  final trimmed = group.trim();
  if (trimmed.isEmpty) return '其他';
  return _groupAliases[trimmed.toLowerCase()] ?? trimmed;
}

/// Merge every platform's categories by group + exact name. Category ids stay
/// per-platform: one merged entry keeps a branch per platform, and each branch
/// is fetched, paged and retried on its own.
List<_AggCategory> _aggregateCategories(List<CategoryGroup> groups) {
  final merged = <String, List<_AggBranch>>{};
  final names = <String, String>{};
  final groupNames = <String, String>{};
  for (final group in groups) {
    for (final category in group.categories) {
      final name = category.name.trim();
      if (category.id.trim().isEmpty || name.isEmpty) continue;
      final groupName = _normalizeGroup(category.group);
      final key = '$groupName|${name.toLowerCase()}';
      final branches = merged.putIfAbsent(key, () => []);
      if (branches.any((b) => b.source == group.source)) continue;
      names.putIfAbsent(key, () => name);
      groupNames.putIfAbsent(key, () => groupName);
      branches.add(
        _AggBranch(
          source: group.source,
          categoryId: category.id,
          count: category.count,
        ),
      );
    }
  }
  return [
    for (final entry in merged.entries)
      _AggCategory(
        key: entry.key,
        name: names[entry.key]!,
        group: groupNames[entry.key]!,
        branches: entry.value,
      ),
  ];
}

// -------------------------------------------------------------------- widgets

/// Section heading: 17px title, one line of context, one text action.
class _Head extends StatelessWidget {
  const _Head({
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
    this.icon = Icons.add_rounded,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  final IconData icon;

  /// Sits on the title line, right aligned (the 推荐/分类 switch). The subtitle
  /// keeps the full width below it, so a switch never squeezes a sentence.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
              if (action != null)
                TextButton.icon(
                  onPressed: onAction,
                  icon: Icon(icon, size: 15),
                  label: Text(action!),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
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
    );
  }
}

/// 推荐 / 分类 segmented switch.
class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.mode, required this.onSelect});

  final _Browse mode;
  final ValueChanged<_Browse> onSelect;

  @override
  Widget build(BuildContext context) {
    Widget option(_Browse value, String label, IconData icon) {
      final active = mode == value;
      final chip = ClickCursor(
        child: GestureDetector(
          onTap: () => onSelect(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: active ? AppColors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: active ? AppColors.onAccent : context.neutral(0.5),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: active ? AppColors.onAccent : context.neutral(0.55),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return chip;
    }

    return Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option(_Browse.recommend, '推荐', Icons.auto_awesome_rounded),
          const SizedBox(width: 2),
          option(_Browse.category, '分类', Icons.category_rounded),
        ],
      ),
    );
  }
}

/// "更多 N 个" / "收起" — sized like a pill so it sits inside a [PillWrap].
class _ChipTextAction extends StatelessWidget {
  const _ChipTextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClickCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: context.neutral(0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 编辑推荐: a full-width cover with the title pressed into a bottom scrim.
class _FeaturePlaylist extends StatelessWidget {
  const _FeaturePlaylist({
    required this.playlist,
    required this.height,
    required this.onTap,
  });

  final Playlist playlist;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = [
      '编辑推荐',
      if (playlist.playCount > 0) '${formatCount(playlist.playCount)}次播放',
      if (playlist.creator.isNotEmpty) playlist.creator,
    ].join(' · ');
    return HoverLift(
      scale: 1.005,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverArt(
                  url: playlist.cover,
                  size: height,
                  radius: 0,
                  seed: playlist.name,
                  fill: true,
                  icon: Icons.queue_music_rounded,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0),
                        Colors.black.withValues(alpha: 0.12),
                        Colors.black.withValues(alpha: 0.68),
                      ],
                      stops: const [0.25, 0.55, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          height: 1.2,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Per-platform heading inside an aggregated category.
class _SourceSectionHead extends StatelessWidget {
  const _SourceSectionHead({required this.name, required this.count});

  final String name;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          Text(
            count > 0 ? '共 $count 个歌单' : '未提供数量',
            style: TextStyle(fontSize: 11, color: context.neutral(0.36)),
          ),
        ],
      ),
    );
  }
}

/// Loading / failed / no-more line under a paged grid.
class _PagingFooter extends StatelessWidget {
  const _PagingFooter({
    required this.loading,
    required this.loadingLabel,
    required this.error,
    required this.onRetry,
    required this.end,
  });

  final bool loading;
  final String loadingLabel;
  final String? error;
  final VoidCallback onRetry;
  final bool end;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '下一页没有加载出来',
            style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            child: const Text('重试'),
          ),
        ],
      );
    }
    if (loading) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: context.neutral(0.45),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            loadingLabel,
            style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
          ),
        ],
      );
    }
    if (!end) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            child: const Text('加载更多'),
          ),
        ],
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          '没有更多了',
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.32)),
        ),
      ),
    );
  }
}

/// Inline failure with a retry button and an optional second action.
class _ErrorBlock extends StatelessWidget {
  const _ErrorBlock({
    required this.title,
    this.message,
    this.onRetry,
    this.action,
  });

  final String title;
  final String? message;
  final VoidCallback? onRetry;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_off_rounded, size: 16, color: context.neutral(0.45)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (message != null && message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              message!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, height: 1.45, color: context.neutral(0.42)),
            ),
          ],
          if (onRetry != null || action != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (onRetry != null)
                  OutlinedButton(
                    onPressed: onRetry,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: context.subtleBorder),
                      foregroundColor: context.neutral(0.7),
                    ),
                    child: const Text('重试'),
                  ),
                if (onRetry != null && action != null) const SizedBox(width: 8),
                if (action != null) action!,
              ],
            ),
          ],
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