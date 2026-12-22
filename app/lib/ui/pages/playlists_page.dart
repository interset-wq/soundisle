import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/failure_text.dart';
import '../widgets/pills.dart';
import '../widgets/media_cards.dart';
import '../widgets/song_tile.dart';
import 'settings/settings_shell.dart';

part 'playlists_page.widgets.dart';

/// How the online half of the page is browsed. myMusic splits 推荐 and 分类 into
/// two modes of one page instead of stacking them, so neither section buries
/// the other and the source chip row only has to be answered once.
enum _Browse { recommend, category }

const _pageSize = 30;

/// 歌单：本地歌单 + 平台推荐 + 分类浏览。
///
/// The user's own playlists stay at the top (they are what you came back to).
/// Below them one source chip row and a mode toggle drive either the
/// "editor's picks" feed or the category browser. Picking 全部音源 merges every
/// platform's categories by group + name, then shows each platform's own
/// playlists in its own section with its own paging.
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key, this.active = true, this.onOpenSearch});

  /// Shell keeps every tab mounted in an [IndexedStack], so the page is built
  /// at startup while sitting offscreen. Loading only starts once the tab is
  /// actually shown for the first time, or the skeleton would flash invisibly
  /// at launch and the user would never see it.
  final bool active;

  /// Opens the search page; null hides the top-right search icon.
  final VoidCallback? onOpenSearch;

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

  // Signed-in platform playlists for the current source.
  List<Playlist> _userLists = const [];
  bool _userLoading = false;
  String? _userError;
  int _userToken = 0;

  bool _bootstrapped = false;

  /// 骨架屏最短展示时长：本地核心响应太快，骨架会一闪而过甚至完全
  /// 看不见，所以把每次加载的骨架至少拉到这个节奏。
  static const _skeletonMin = Duration(milliseconds: 700);

  Future<void> _holdSkeleton(Stopwatch clock) async {
    final left = _skeletonMin - clock.elapsed;
    if (left > Duration.zero) await Future<void>.delayed(left);
  }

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

  @override
  void didUpdateWidget(covariant PlaylistsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 首次切到本 tab 时 shell 才把 active 置真，这里补上第一次加载。
    _ensureBootstrapped();
  }

  List<SourceInfo> _sourcesFor(AppState app, _Browse mode) => _orderedSources(
    app,
    mode == _Browse.recommend
        ? (s) => s.recommend
        : (s) => s.categories && s.categoryPlaylists,
  );

  void _ensureBootstrapped() {
    if (_bootstrapped || !widget.active) return;
    final app = context.read<AppState>();
    final rec = _sourcesFor(app, _Browse.recommend);
    final cat = _sourcesFor(app, _Browse.category);
    if (rec.isEmpty && cat.isEmpty) return;
    _bootstrapped = true;
    if (_mode == _Browse.recommend && rec.isEmpty) {
      _mode = _Browse.category;
    } else if (_mode == _Browse.category && cat.isEmpty) {
      _mode = _Browse.recommend;
    }
    final sources = _mode == _Browse.recommend ? rec : cat;
    if (sources.isNotEmpty) _source = sources.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadCurrent();
    });
  }

  List<SourceInfo> _orderedSources(
    AppState app,
    bool Function(SourceInfo) keep,
  ) {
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
    if (_scroll.position.extentAfter > 600) return;
    _loadMore();
  }

  Future<void> _loadCurrent() async {
    if (!mounted) return;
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
      if (info.categories && info.categoryPlaylists) {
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
    unawaited(_loadUserPlaylists(info));
  }

  Future<void> _loadUserPlaylists(SourceInfo info) async {
    final source = _source;
    final token = ++_userToken;
    if (!info.userPlaylists || source.isEmpty) {
      if (mounted) {
        setState(() {
          _userLists = const [];
          _userLoading = false;
          _userError = null;
        });
      }
      return;
    }
    final api = context.read<ApiClient>();
    setState(() {
      _userLoading = true;
      _userError = null;
    });
    try {
      final lists = await api.userPlaylists(source);
      if (!mounted || token != _userToken || source != _source) return;
      setState(() {
        _userLists = lists;
        _userLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _userToken || source != _source) return;
      setState(() {
        _userLists = const [];
        _userError = friendlyFailure(error);
        _userLoading = false;
      });
    }
  }

  void _selectSource(String id) {
    if (id == _source) return;
    setState(() {
      _source = id;
      // 清空内容列表，立即显示骨架屏（各加载器会置自己的 loading 标志），
      // 不保留旧音源的内容。
      _rec = const [];
      _recError = null;
      _categories = const [];
      _group = '全部';
      _catsExpanded = false;
      _categoryId = '';
      _catItems = const [];
      _catError = null;
      _moreError = null;
      _hasMore = false;
      _userLists = const [];
      _userError = null;
      _userLoading = false;
      _userToken++;
    });
    _loadCurrent();
  }

  void _selectMode(_Browse mode) {
    if (mode == _mode) return;
    final app = context.read<AppState>();
    final sources = _sourcesFor(app, mode);
    if (sources.isEmpty) return;
    setState(() {
      _mode = mode;
      if (!sources.any((s) => s.id == _source)) {
        _source = sources.first.id;
      }
      _rec = const [];
      _recError = null;
      _categories = const [];
      _categoryId = '';
      _catItems = const [];
      _catError = null;
      _moreError = null;
      _hasMore = false;
      _userLists = const [];
      _userError = null;
      _userToken++;
    });
    _loadCurrent();
  }

  // ---------------------------------------------------------------- recommend

  Future<void> _loadRecommend() async {
    if (_source.isEmpty) return;
    final api = context.read<ApiClient>();
    final token = ++_recToken;
    final clock = Stopwatch()..start();
    setState(() {
      _recLoading = true;
      _recError = null;
      _rec = const [];
    });
    try {
      final items = await api.recommend(_source);
      if (!mounted || token != _recToken) return;
      await _holdSkeleton(clock);
      if (!mounted || token != _recToken) return;
      setState(() {
        _rec = items;
        _recLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _recToken) return;
      await _holdSkeleton(clock);
      if (!mounted || token != _recToken) return;
      setState(() {
        _recLoading = false;
        _recError = friendlyFailure(error);
      });
    }
  }

  // --------------------------------------------------------------- categories

  Future<void> _loadCategories() async {
    if (_source.isEmpty) return;
    final api = context.read<ApiClient>();
    final token = ++_catToken;
    final clock = Stopwatch()..start();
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
      await _holdSkeleton(clock);
      if (!mounted || token != _catToken) return;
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
      await _holdSkeleton(clock);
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
      if (_group == '全部' || c.group.trim() == _group || c.group.trim().isEmpty)
        c,
  ];

  Future<void> _loadCategoryItems() async {
    // An empty id is the platform's own "全部" bucket, not a missing category.
    if (_categories.isEmpty) return;
    final api = context.read<ApiClient>();
    final source = _source;
    final categoryId = _categoryId;
    final token = ++_catToken;
    final clock = Stopwatch()..start();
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
      await _holdSkeleton(clock);
      if (!mounted || token != _catToken) return;
      setState(() {
        _catItems = items;
        _catPage = 1;
        _hasMore = items.length >= _pageSize;
        _catLoading = false;
      });
    } catch (error) {
      if (!mounted || token != _catToken) return;
      await _holdSkeleton(clock);
      if (!mounted || token != _catToken) return;
      setState(() {
        _catLoading = false;
        _catError = friendlyFailure(error);
      });
    }
  }

  Future<void> _loadMore() async {
    if (_catLoading || _catLoadingMore || !_hasMore || _moreError != null)
      return;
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
        _catItems = [
          ..._catItems,
          ...items.where((e) => !seen.contains(e.key)),
        ];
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

  // ------------------------------------------------------------------ actions

  Future<void> _refresh() async {
    if (_source.isEmpty) return;
    await _loadCurrent();
  }

  // -------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    _ensureBootstrapped();
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 560;
    final horizontal = phone ? 16.0 : 24.0;
    final phoneShell = !usesDesktopShell(context);
    final recSources = _sourcesFor(app, _Browse.recommend);
    final catSources = _sourcesFor(app, _Browse.category);
    // If availability changed while mounted, move to a still-supported mode.
    if (_bootstrapped &&
        recSources.isEmpty &&
        catSources.isEmpty &&
        _source.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _source = '';
            _rec = const [];
            _categories = const [];
            _catItems = const [];
            _userLists = const [];
            _recLoading = false;
            _catLoading = false;
            _userLoading = false;
          });
        }
      });
    } else if (_bootstrapped &&
        recSources.isEmpty &&
        _mode == _Browse.recommend &&
        catSources.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _selectMode(_Browse.category);
      });
    } else if (_bootstrapped &&
        catSources.isEmpty &&
        _mode == _Browse.category &&
        recSources.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _selectMode(_Browse.recommend);
      });
    }
    final onlineSources = _mode == _Browse.recommend ? recSources : catSources;
    if (onlineSources.isNotEmpty &&
        !onlineSources.any((s) => s.id == _source) &&
        !_bootstrapped) {
      _ensureBootstrapped();
    } else if (onlineSources.isNotEmpty &&
        !onlineSources.any((s) => s.id == _source) &&
        _bootstrapped) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _source != onlineSources.first.id) {
          _selectSource(onlineSources.first.id);
        }
      });
    }
    final toggle = recSources.isNotEmpty && catSources.isNotEmpty
        ? _ModeToggle(mode: _mode, onSelect: _selectMode)
        : null;

    // 我的歌单 lives in 音乐库 now; this page is only the discovery channels,
    // so it opens straight into the source pills. The 推荐/分类 switch rides
    // the header on the phone shell and the chip row on wide windows.
    final hasAnySources = recSources.isNotEmpty || catSources.isNotEmpty;
    final slivers = <Widget>[
      if (phoneShell)
        PageHeaderBar(
          title: '歌单',
          actions: [
            if (widget.onOpenSearch != null)
              IconButton(
                tooltip: '搜索',
                onPressed: widget.onOpenSearch,
                icon: const Icon(Icons.search_rounded, size: 21),
              ),
            if (toggle != null)
              Padding(padding: const EdgeInsets.only(right: 4), child: toggle),
          ],
        ),
      if (!phoneShell)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      Text(
                        '\u6b4c\u5355',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        '\u4ece\u5404\u5e73\u53f0\u63a8\u8350\u4e0e\u5206\u7c7b\u91cc\u627e\u5230\u4e0b\u4e00\u9996\u559c\u6b22\u7684\u6b4c',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.neutral(0.42),
                        ),
                      ),
                    ],
                  ),
                ),
                if (toggle != null) ...[const SizedBox(width: 12), toggle],
              ],
            ),
          ),
        ),
      if (!hasAnySources)
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyState(
            icon: Icons.queue_music_rounded,
            title: '当前没有支持在线歌单的音源',
            subtitle: '已启用的音源都不提供推荐歌单或分类歌单。可以到「设置 → 音源」开启网易云、QQ 音乐、酷狗等支持歌单的音源。',
            action: FilledButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
              child: const Text('去音源设置'),
            ),
          ),
        )
      else if (onlineSources.isNotEmpty) ...[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            phone ? 8 : 10,
            horizontal,
            0,
          ),
          sliver: SliverToBoxAdapter(child: _sourcePills(onlineSources)),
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

  Widget _sourcePills(List<SourceInfo> sources) {
    return PillRow(
      items: [for (final s in sources) PillItem(s.id, s.name)],
      selected: _source,
      onSelect: _selectSource,
    );
  }

  List<Widget> _contentSlivers(
    AppState app, {
    required bool phone,
    required double horizontal,
  }) {
    final info = app.sourceInfo(_source);
    final user = <Widget>[];
    if (info?.userPlaylists == true && (_userLoading || _userError != null)) {
      user.add(
        _block(
          _userLoading
              ? const _PlaylistGridSkeleton(rows: 1)
              : _ErrorBlock(
                  title: '平台歌单没有加载出来',
                  message:
                      '${app.sourceName(_source)}：${_userError ?? ''}\n个人歌单通常需要先在「设置 → 账号」登录对应平台。',
                  onRetry: () => _loadUserPlaylists(info!),
                ),
          horizontal,
          top: 18,
        ),
      );
    } else if (_userLists.isNotEmpty) {
      user.addAll([
        _block(
          _Head(
            title: '我的平台歌单',
            subtitle: '${app.sourceName(_source)} · ${_userLists.length} 个',
          ),
          horizontal,
          top: 22,
        ),
        _block(
          _PlaylistGrid(
            playlists: _userLists,
            minCardWidth: phone ? 130 : 168,
            onOpen: (playlist) => openPlaylist(context, playlist),
          ),
          horizontal,
          top: 0,
        ),
      ]);
    }
    final body = _mode == _Browse.recommend
        ? _recommendSlivers(app, phone: phone, horizontal: horizontal)
        : _categorySlivers(app, phone: phone, horizontal: horizontal);
    return [...user, ...body];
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
        _block(const _Head(title: '为你推荐'), horizontal, top: 20),
        _block(const _PlaylistGridSkeleton(rows: 3), horizontal, top: 0),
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
    final window = _rec;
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
    return [
      _block(const _Head(title: '为你推荐'), horizontal, top: 22),
      _block(
        _PlaylistGrid(
          playlists: window,
          minCardWidth: phone ? 130 : 168,
          onOpen: (playlist) => openPlaylist(context, playlist),
        ),
        horizontal,
        top: 0,
      ),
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
        _block(const _PlaylistGridSkeleton(rows: 3), horizontal, top: 20),
      ];
    }
    if (_categories.isEmpty) {
      return [
        _block(
          _ErrorBlock(
            title: (info != null && info.categories && info.categoryPlaylists)
                ? '分类列表没有加载出来'
                : '这个音源没有提供歌单分类',
            message: (info != null && info.categories && info.categoryPlaylists)
                ? _catError
                : '换一个音源再试，推荐歌单不受影响。',
            onRetry: (info != null && info.categories && info.categoryPlaylists)
                ? _loadCategories
                : null,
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
        _Head(title: selectedName, subtitle: count > 0 ? '共 $count 个歌单' : null),
        horizontal,
        top: 22,
      ),
      if (_catLoading)
        _block(const _PlaylistGridSkeleton(rows: 2), horizontal, top: 0)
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

  /// "换成 QQ 音乐" — offered next to every error when another source exists.
  FilledButton? _otherSource(AppState app) {
    final sources = [
      ..._sourcesFor(app, _Browse.recommend),
      ..._sourcesFor(app, _Browse.category),
    ];
    final seen = <String>{};
    final unique = [
      for (final s in sources)
        if (seen.add(s.id)) s,
    ];
    final other = unique.where((s) => s.id != _source).toList();
    if (other.isEmpty) return null;
    return FilledButton(
      onPressed: () => _selectSource(other.first.id),
      child: Text('换成${other.first.name}'),
    );
  }
}

/// Inline failure with a retry button and an optional second action.
