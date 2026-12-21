import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../../core/search_aggregate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/common.dart';
import '../widgets/media_cards.dart';
import '../widgets/song_tile.dart';
import 'playlist_page.dart';

const _searchTypes = ['song', 'playlist', 'album'];
const _historyKey = 'search_history_v1';
const _suggestions = ['周杰伦', '林俊杰', '陈奕迅', '邓紫棋', '五月天', '薛之谦', '毛不易', 'Taylor Swift'];

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.showBack = true,
    this.initialQuery,
    this.initialType = 'song',
  });

  final bool showBack;

  /// Runs this search right after the page opens. Used when the player's
  /// artist/album links push a standalone search page.
  final String? initialQuery;
  final String initialType;

  @override
  State<SearchPage> createState() => SearchPageState();
}

class SearchPageState extends State<SearchPage> with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(length: 3, vsync: this);
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  final Map<String, SearchResponse> _results = {};
  final Set<String> _loadingTypes = {};
  final Map<String, String> _errors = {};
  List<String> _history = [];
  int _visibleCount = 20;
  List<Song> _hot = const [];
  String _hotSource = '';
  bool _hotLoading = true;
  String _lastQuery = '';
  // Incremented for every new query/source change so an older, slower request
  // cannot overwrite the results of a newer search.
  int _searchGeneration = 0;
  bool _parsingLink = false;

  String get _currentType => _searchTypes[_tabController.index];

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) return;
      final type = _currentType;
      if (_lastQuery.isNotEmpty && !_results.containsKey(type) && !_loadingTypes.contains(type)) {
        _searchType(type);
      }
    });
    _loadHistory();
    unawaited(_loadHot());
    final initial = widget.initialQuery?.trim();
    if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runInitialSearch(initial, widget.initialType);
      });
    }
  }

  Future<void> _runInitialSearch(String query, String type) async {
    if (!mounted) return;
    search(query, type: type);
  }

  /// Loads the hot songs chart for the landing page. Tries each source in
  /// order so one flaky provider does not hide the section.
  Future<void> _loadHot() async {
    final api = context.read<ApiClient>();
    for (final source in const ['netease', 'qq', 'kugou']) {
      try {
        final songs = await api.hotSongs(source, limit: 10);
        if (songs.isEmpty) continue;
        if (!mounted) return;
        setState(() {
          _hot = songs;
          _hotSource = source;
          _hotLoading = false;
        });
        return;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _hotLoading = false);
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_historyKey) ?? const [];
    if (!mounted) return;
    setState(() => _history = stored);
  }

  Future<void> _saveHistory(String query) async {
    if (query.isEmpty) return;
    final next = <String>[query, ..._history.where((e) => e != query)].take(12).toList();
    setState(() => _history = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_historyKey, next);
  }

  Future<void> _clearHistory() async {
    setState(() => _history = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }

  Future<void> _removeHistory(String query) async {
    final next = _history.where((e) => e != query).toList();
    setState(() => _history = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_historyKey, next);
  }

  void focusSearch() {
    _focusNode.requestFocus();
    _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  /// Runs a search requested from another page (for example tapping the
  /// artist or album on the player). [type] is one of `song`, `playlist` or
  /// `album`; the matching tab is selected before the request so the results
  /// appear where the user expects them.
  void search(String raw, {String type = 'song'}) {
    final query = raw.trim();
    if (query.isEmpty) return;
    final at = _searchTypes.indexOf(type);
    if (at >= 0) _tabController.index = at;
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    unawaited(_submit(query));
  }

  bool _looksLikeLink(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        value.contains('music.163.com') ||
        value.contains('y.qq.com') ||
        value.contains('kugou.com') ||
        value.contains('kuwo.cn') ||
        value.contains('bilibili.com');
  }

  Future<void> _submit(String raw) async {
    final query = raw.trim();
    if (query.isEmpty) return;
    _focusNode.unfocus();
    if (_looksLikeLink(query)) {
      await _parseLink(query);
      return;
    }
    setState(() {
      _lastQuery = query;
      _searchGeneration++;
      _results.clear();
      _errors.clear();
      _loadingTypes.clear();
    });
    unawaited(_saveHistory(query));
    await _searchType(_currentType);
  }

  Future<void> _parseLink(String link) async {
    final api = context.read<ApiClient>();
    setState(() {
      _parsingLink = true;
      _lastQuery = link;
    });
    try {
      final detail = await api.parseLink(link);
      if (!mounted) return;
      final playlist = detail.playlist;
      if (playlist != null && detail.songs.isNotEmpty) {
        openPlaylist(
          context,
          playlist,
          initialSongs: detail.songs,
          type: detail.type == 'album' ? 'album' : 'playlist',
        );
        return;
      }
      if (detail.songs.isNotEmpty) {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PlaylistPage(
            source: detail.songs.first.source,
            name: playlist?.name ?? '链接解析结果',
            cover: playlist?.cover ?? detail.songs.first.cover,
            creator: playlist?.creator ?? '',
            initialSongs: detail.songs,
          ),
        ));
        return;
      }
      final song = detail.song;
      if (song != null) {
        await context.read<PlayerController>().playSong(song, queue: [song], startIndex: 0);
        return;
      }
      if (mounted) showAppSnack(context, '没有从链接中解析到歌曲');
    } catch (error) {
      if (mounted) showAppSnack(context, error is ApiException ? error.message : '$error');
    } finally {
      if (mounted) setState(() => _parsingLink = false);
    }
  }

  Future<void> _searchType(String type) async {
    if (_lastQuery.isEmpty) return;
    if (_loadingTypes.contains(type)) return;
    if (_results.containsKey(type) && _errors[type] == null) return;
    final api = context.read<ApiClient>();
    final sources = context
        .read<AppState>()
        .enabledSources
        .where((e) => e.search)
        .map((e) => e.id)
        .toList();
    final generation = _searchGeneration;
    final query = _lastQuery;
    setState(() {
      _loadingTypes.add(type);
      _errors.remove(type);
      _visibleCount = 20;
    });
    try {
      final response = await api.search(
        query: query,
        type: type,
        sources: sources.isEmpty ? const ['netease'] : sources,
        limit: 100,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results[type] = response;
      });
    } catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _errors[type] = error is ApiException ? error.message : '$error';
      });
    } finally {
      // A newer search owns the loading flag now; do not clear it here.
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _loadingTypes.remove(type);
        });
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ContentFrame(
          maxWidth: kHomeMaxWidth,
          child: Column(
            children: [
              _searchHeader(context),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
                child: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                indicatorSize: TabBarIndicatorSize.tab,
                indicator: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                indicatorPadding: const EdgeInsets.symmetric(horizontal: 2),
                splashFactory: NoSplash.splashFactory,
                overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                dividerColor: Colors.transparent,
                labelColor: AppColors.accent,
                unselectedLabelColor: context.neutral(0.48),
                labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                unselectedLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                labelPadding: const EdgeInsets.symmetric(horizontal: 16),
                tabs: const [
                  Tab(height: 34, text: '单曲'),
                  Tab(height: 34, text: '歌单'),
                  Tab(height: 34, text: '专辑'),
                ],
              ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    for (final type in _searchTypes) _buildTypeTab(type),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
      child: Row(
        children: [
          if (widget.showBack)
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              tooltip: '返回',
            )
          else
            const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh
                    .withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: context.subtleBorder),
              ),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: false,
                textInputAction: TextInputAction.search,
                onSubmitted: _submit,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: '搜索歌曲、歌手、歌单或粘贴链接',
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  prefixIcon: Icon(Icons.search_rounded, size: 20, color: context.neutral(0.45)),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (context, value, _) {
                      if (value.text.isEmpty) return const SizedBox.shrink();
                      return IconButton(
                        icon: Icon(Icons.close_rounded, size: 18, color: context.neutral(0.45)),
                        onPressed: () {
                          _controller.clear();
                          setState(() {
                            _lastQuery = '';
                            _results.clear();
                            _errors.clear();
                          });
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: '搜索',
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: context.accentGradient,
                borderRadius: BorderRadius.circular(AppRadius.md),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.accent.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InkWell(
                  mouseCursor: SystemMouseCursors.click,
                  onTap: () => _submit(_controller.text),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 19,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeTab(String type) {
    if (_lastQuery.isEmpty) {
      return _buildLanding();
    }
    if (_parsingLink) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    final error = _errors[type];
    if (error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: '搜索失败',
        subtitle: error,
        action: FilledButton(onPressed: () => _searchType(type), child: const Text('重试')),
      );
    }
    final response = _results[type];
    if (response == null || _loadingTypes.contains(type)) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: LoadingList(count: 7),
      );
    }
    return type == 'song' ? _buildSongResults(response) : _buildListResults(response, type);
  }

  Widget _buildLanding() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 120),
      physics: const BouncingScrollPhysics(),
      children: [
        if (_history.isNotEmpty) ...[
          Row(
            children: [
              const Text('最近搜索', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              const Spacer(),
              TextButton(
                onPressed: _clearHistory,
                child: Text('清空', style: TextStyle(fontSize: 11.5, color: context.neutral(0.42))),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in _history)
                InputChip(
                  label: Text(item),
                  avatar: Icon(Icons.history_rounded, size: 14, color: context.neutral(0.4)),
                  labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: context.neutral(0.72)),
                  backgroundColor: context.subtleFill,
                  side: BorderSide(color: context.subtleBorder),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
                  ),
                  deleteIcon: Icon(Icons.close_rounded, size: 14, color: context.neutral(0.4)),
                  deleteIconColor: context.neutral(0.4),
                  onDeleted: () => _removeHistory(item),
                  onPressed: () {
                    _controller.text = item;
                    _submit(item);
                  },
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        if (_hotLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_hot.isNotEmpty) ...[
          Row(
            children: [
              const Text('热歌榜', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text(
                context.read<AppState>().sourceName(_hotSource),
                style: TextStyle(fontSize: 11, color: context.neutral(0.4)),
              ),
            ],
          ),
          for (var i = 0; i < _hot.length; i++) _hotRow(i, _hot[i]),
          const SizedBox(height: 24),
        ],
        const Text('大家都在搜', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in _suggestions)
              ActionChip(
                label: Text(item),
                labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: context.neutral(0.78)),
                backgroundColor: context.subtleFill,
                side: BorderSide(color: context.subtleBorder),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
                ),
                onPressed: () {
                  _controller.text = item;
                  _submit(item);
                },
              ),
          ],
        ),
        const SizedBox(height: 30),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.accent.withValues(alpha: 0.14),
                AppColors.accentAlt.withValues(alpha: 0.06),
              ],
            ),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.18)),
          ),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 20, color: AppColors.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '支持直接粘贴网易云、QQ 音乐、酷狗、酷我、B 站等平台链接',
                  style: TextStyle(fontSize: 11.5, height: 1.45, color: context.neutral(0.62)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One hot-chart row: tapping plays the song and continues through the
  /// rest of the chart.
  Widget _hotRow(int index, Song song) {
    return _HotRow(
      index: index,
      song: song,
      onTap: () => playSongList(context, _hot, index),
    );
  }

  /// 聚合歌曲结果：完整移植 myMusic 的 TrackMatcher——
  /// 归一化 + 模糊评分分组（标题/歌手/时长/专辑）+ RRF 覆盖度排名，
  /// 多平台一致出现的官方版本排前。
  /// 加载更多：一次拉取 limit=100 的结果，本地手动分页（每页 20 条），
  /// 用户往往在前 20 条就能找到想要的。
  void _loadMore() {
    setState(() => _visibleCount += 20);
  }

  List<AggregatedSong> _aggregateSongs(SearchResponse response, String query) {
    return aggregateSearchResults(response, query: query);
  }

  Widget _buildSongResults(SearchResponse response) {
    final groups = response.groups.where((g) => g.songs.isNotEmpty || g.error.isNotEmpty).toList();
    final total = response.groups.fold<int>(0, (sum, g) => sum + g.songs.length);
    if (total == 0) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到「$_lastQuery」',
        subtitle: groups.any((g) => g.error.isNotEmpty)
            ? groups.map((g) => g.error).where((e) => e.isNotEmpty).toSet().join('\n')
            : '换个关键词或切换更多音乐源试试',
      );
    }
    final aggregated = _aggregateSongs(response, _lastQuery);
    final visible = aggregated.take(_visibleCount).toList();
    final songs = visible.map((e) => e.song).toList();
    final hasMore = aggregated.length > visible.length;
    final sourceCount = groups.where((g) => g.songs.isNotEmpty).length;
    final loadingMore = _loadingTypes.contains(_currentType);
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Text(
              '聚合 $total 首结果 · 命中 $sourceCount 个平台 · ${response.tookMs}ms',
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.48)),
            ),
          ),
        ),
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (context, index) {
            return _AggregatedSongRow(
              entry: visible[index],
              index: index,
              songs: songs,
            );
          },
        ),
        if (!hasMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  '已显示全部结果',
                  style: TextStyle(fontSize: 10.5),
                ),
              ),
            ),
          )
        else
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: loadingMore
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : OutlinedButton.icon(
                        onPressed: _loadMore,
                        icon: const Icon(Icons.expand_more_rounded, size: 17),
                        label: const Text('加载更多'),
                      ),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  Widget _buildListResults(SearchResponse response, String type) {
    final groups = response.groups.where((g) => g.playlists.isNotEmpty || g.error.isNotEmpty).toList();
    final total = response.groups.fold<int>(0, (sum, g) => sum + g.playlists.length);
    if (total == 0) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: type == 'album' ? '没有找到相关专辑' : '没有找到相关歌单',
        subtitle: groups.any((g) => g.error.isNotEmpty)
            ? groups.map((g) => g.error).where((e) => e.isNotEmpty).toSet().join('\n')
            : '换个关键词或切换更多音乐源试试',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 1100
            ? 6
            : width >= 880
                ? 5
                : width >= 640
                    ? 4
                    : width >= 430
                        ? 3
                        : 2;
        const spacing = 14.0;
        final tileWidth = (width - 32 - spacing * (columns - 1)) / columns;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text(
                  '找到 $total 个${type == 'album' ? '专辑' : '歌单'} · ${response.tookMs}ms',
                  style: TextStyle(fontSize: 11.5, color: context.neutral(0.48)),
                ),
              ),
            ),
            for (final group in groups)
              if (group.playlists.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                    child: Row(
                      children: [
                        SourceBadge(name: group.name),
                        const SizedBox(width: 8),
                        Text('${group.playlists.length} 个${type == 'album' ? '专辑' : '歌单'}',
                            style: TextStyle(fontSize: 10.5, color: context.neutral(0.45))),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: spacing,
                      mainAxisSpacing: 18,
                      // 文本区预算必须 ≥ PlaylistCard 的实际高度：8 间距 +
                      // 两行标题（13px×1.3×2≈34）+ 2 间距 + 一行创建者 ≈59，
                      // 之前给 52 时两行标题的卡片稳定溢出 7px 左右。
                      childAspectRatio: tileWidth / (tileWidth + 60),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final playlist = group.playlists[index];
                        return HoverLift(
                          child: PlaylistCard(
                            playlist: playlist,
                            width: tileWidth,
                            onTap: () => openPlaylist(context, playlist, type: type),
                          ),
                        );
                      },
                      childCount: group.playlists.length,
                    ),
                  ),
                ),
              ],
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        );
      },
    );
  }
}

/// Source filter pill: 30px, hairline, accent tint when picked.
/// One hot-chart row: tapping plays the song and continues through the
  /// rest of the chart.
class _HotRow extends StatefulWidget {
  const _HotRow({
    required this.index,
    required this.song,
    required this.onTap,
  });

  final int index;
  final Song song;
  final VoidCallback onTap;

  @override
  State<_HotRow> createState() => _HotRowState();
}

class _HotRowState extends State<_HotRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final top = widget.index < 3;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover
                ? Theme.of(context).colorScheme.surfaceContainerHigh.withValues(alpha: 0.55)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  '${widget.index + 1}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: top ? FontWeight.w800 : FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: top ? AppColors.accent : context.neutral(0.32),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: _hover ? 1 : 0,
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: context.neutral(0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// 聚合结果行：非表格的普通列表行，行内直接显示命中的音源徽章。
class _AggregatedSongRow extends StatelessWidget {
  const _AggregatedSongRow({
    required this.entry,
    required this.index,
    required this.songs,
  });

  final AggregatedSong entry;
  final int index;
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    final song = entry.song;
    final app = context.watch<AppState>();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: () => playSongList(context, songs, index),
      onLongPress: () => showSongActions(context, song),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            CoverArt(
              url: app.api.coverUrl(song.cover, source: song.source),
              size: 46,
              radius: 12,
              seed: song.key,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      for (final source in entry.sources.take(3))
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: SourceBadge(name: source, dense: true),
                        ),
                      if (entry.sources.length > 3)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            '+${entry.sources.length - 3}',
                            style: TextStyle(
                              fontSize: 9.5,
                              color: context.neutral(0.45),
                            ),
                          ),
                        ),
                      Flexible(
                        child: Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: context.neutral(0.45),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (song.bitrate > 0)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  song.bitrate >= 320 ? 'SQ' : (song.bitrate >= 192 ? 'HQ' : ''),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: context.neutral(0.45),
                  ),
                ),
              ),
            Text(
              song.durationText,
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.45)),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.more_vert_rounded, size: 18),
              onPressed: () => showSongActions(context, song),
            ),
          ],
        ),
      ),
    );
  }
}
