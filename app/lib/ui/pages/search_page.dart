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
import '../widgets/pills.dart';
import '../widgets/song_tile.dart';
import 'playlist_page.dart';
import 'settings/settings_shell.dart';

part 'search_page.widgets.dart';

const _searchTypes = ['song', 'playlist', 'album'];
const _historyKey = 'search_history_v1';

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

class SearchPageState extends State<SearchPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  );
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  final Map<String, SearchResponse> _results = {};
  final Set<String> _loadingTypes = {};
  final Map<String, String> _errors = {};
  List<String> _history = [];
  int _visibleCount = 20;
  String _lastQuery = '';
  // Incremented for every new query/source change so an older, slower request
  // cannot overwrite the results of a newer search.
  int _searchGeneration = 0;
  bool _parsingLink = false;

  /// Aggregate presentation is the default; raw source groups are one tap
  /// away so no provider row is hidden behind deduplication.
  bool _bySource = false;

  /// Per-type source filters. Missing/empty means every enabled source that
  /// implements that search type.
  final Map<String, Set<String>> _selectedSources = {};
  final Set<String> _retryingTypes = {};
  bool _statusRequested = false;

  String get _currentType => _searchTypes[_tabController.index];

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) return;
      final type = _currentType;
      if (_lastQuery.isNotEmpty &&
          !_results.containsKey(type) &&
          !_loadingTypes.contains(type)) {
        _searchType(type);
      }
    });
    _loadHistory();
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

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_historyKey) ?? const [];
    if (!mounted) return;
    setState(() => _history = stored);
  }

  Future<void> _saveHistory(String query) async {
    if (query.isEmpty) return;
    final next = <String>[
      query,
      ..._history.where((e) => e != query),
    ].take(12).toList();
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
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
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

  Future<void> _retryFailedSources(String type) async {
    final response = _results[type];
    if (response == null || _retryingTypes.contains(type)) return;
    final failed = [
      for (final group in response.groups)
        if (group.error.isNotEmpty && !group.skipped && group.source.isNotEmpty)
          group.source,
    ].toSet().toList();
    if (failed.isEmpty || _lastQuery.isEmpty) return;
    final api = context.read<ApiClient>();
    final generation = _searchGeneration;
    setState(() => _retryingTypes.add(type));
    try {
      final retry = await api.search(
        query: _lastQuery,
        type: type,
        sources: failed,
        limit: 100,
      );
      if (!mounted || generation != _searchGeneration) return;
      final retryBySource = {for (final g in retry.groups) g.source: g};
      final groups = [
        for (final group in response.groups)
          retryBySource[group.source] ?? group,
      ];
      final total = groups.fold<int>(
        0,
        (sum, g) =>
            sum + (type == 'song' ? g.songs.length : g.playlists.length),
      );
      final results = type == 'song'
          ? [
              ...response.results.where((s) => !failed.contains(s.source)),
              ...retry.results,
            ]
          : response.results;
      setState(() {
        _results[type] = SearchResponse(
          query: response.query,
          type: response.type,
          quality: response.quality,
          groups: groups,
          results: results,
          total: total,
          tookMs: response.tookMs + retry.tookMs,
          raw: {...response.raw, 'retriedSources': failed},
        );
      });
    } catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      showAppSnack(
        context,
        '重试失败音源失败：${error is ApiException ? error.message : error}',
      );
    } finally {
      if (mounted) setState(() => _retryingTypes.remove(type));
    }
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
      _visibleCount = 20;
      _bySource = false;
    });
    unawaited(_saveHistory(query));
    await _searchType(_currentType);
  }

  List<SourceInfo> _supportedSources(String type) {
    final app = context.read<AppState>();
    if (app.sources.isEmpty) return const [];
    return [
      for (final source in app.enabledSources)
        if (source.searchFor(type)) source,
    ];
  }

  List<String> _sourcesForType(String type) {
    final app = context.read<AppState>();
    if (app.sources.isEmpty) return const ['netease'];
    final supported = _supportedSources(type);
    if (supported.isEmpty) return const [];
    final selected = _selectedSources[type];
    if (selected == null || selected.isEmpty) {
      return supported.map((e) => e.id).toList(growable: false);
    }
    final picked = [
      for (final source in supported)
        if (selected.contains(source.id)) source.id,
    ];
    return picked.isEmpty
        ? supported.map((e) => e.id).toList(growable: false)
        : picked;
  }

  Set<String> _selectedForType(String type, List<SourceInfo> supported) {
    final selected = _selectedSources[type];
    if (selected == null || selected.isEmpty) {
      return supported.map((e) => e.id).toSet();
    }
    final picked = {
      for (final source in supported)
        if (selected.contains(source.id)) source.id,
    };
    return picked.isEmpty ? supported.map((e) => e.id).toSet() : picked;
  }

  void _toggleSourceFilter(String type, String id) {
    final supported = _supportedSources(type);
    if (supported.isEmpty) return;
    final next = {..._selectedForType(type, supported)};
    if (!next.remove(id)) next.add(id);
    if (next.isEmpty) next.addAll(supported.map((e) => e.id));
    setState(() {
      _selectedSources[type] = next;
      _results.remove(type);
      _errors.remove(type);
      _loadingTypes.remove(type);
      _searchGeneration++;
    });
    if (_lastQuery.isNotEmpty) unawaited(_searchType(type));
  }

  Future<void> _parseLink(String link) async {
    final app = context.read<AppState>();
    if (app.sources.isNotEmpty && !app.enabledSources.any((s) => s.parseLink)) {
      showAppSnack(context, '当前启用的音源都不支持链接解析，可在「设置 → 音源」开启支持的平台');
      return;
    }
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
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PlaylistPage(
              source: detail.songs.first.source,
              name: playlist?.name ?? '链接解析结果',
              cover: playlist?.cover ?? detail.songs.first.cover,
              creator: playlist?.creator ?? '',
              initialSongs: detail.songs,
            ),
          ),
        );
        return;
      }
      final song = detail.song;
      if (song != null) {
        await context.read<PlayerController>().playSong(
          song,
          queue: [song],
          startIndex: 0,
        );
        return;
      }
      if (mounted) showAppSnack(context, '没有从链接中解析到歌曲');
    } catch (error) {
      if (mounted) {
        showAppSnack(context, error is ApiException ? error.message : '$error');
      }
    } finally {
      if (mounted) setState(() => _parsingLink = false);
    }
  }

  Future<void> _searchType(String type) async {
    if (_lastQuery.isEmpty) return;
    if (_loadingTypes.contains(type)) return;
    if (_results.containsKey(type) && _errors[type] == null) return;
    final api = context.read<ApiClient>();
    final app = context.read<AppState>();
    final sources = _sourcesForType(type);
    if (app.sources.isNotEmpty && sources.isEmpty) {
      if (mounted) {
        setState(() {
          _results.remove(type);
          _errors.remove(type);
          _loadingTypes.remove(type);
        });
      }
      return;
    }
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
        // Groups relay every provider row; limit only caps the additive
        // derived ranking in results.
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
    final desktopShell = usesDesktopShell(context);
    final app = context.watch<AppState>();
    if (!_statusRequested && app.sources.isNotEmpty) {
      _statusRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(app.refreshSourceStatuses());
      });
    }
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width < 560 ? 16.0 : 24.0;
    final top = desktopShell ? 12.0 : 6.0;
    return Scaffold(
      // The page is pushed as an opaque route, so it must paint the canvas
      // itself; a transparent Scaffold showed the raw window background
      // (black on Android) behind the light cards.
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: ContentFrame(
          maxWidth: kHomeMaxWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, 0),
                child: _buildHeader(context, desktopShell),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                child: _SearchTabsBar(controller: _tabController),
              ),
              const SizedBox(height: 2),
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

  Widget _buildHeader(BuildContext context, bool desktopShell) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (desktopShell)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '搜索音乐',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '跨平台聚合 · 原始来源结果完整保留',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.neutral(0.42),
                    ),
                  ),
                ),
              ],
            ),
          ),
        SectionCard(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            children: [
              if (widget.showBack)
                IconButton(
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 17),
                  tooltip: '返回',
                  visualDensity: VisualDensity.compact,
                ),
              Expanded(
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: context.subtleFill,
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
                      hintStyle: TextStyle(color: context.neutral(0.38)),
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: context.neutral(0.45),
                      ),
                      suffixIcon: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _controller,
                        builder: (context, value, _) {
                          if (value.text.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return IconButton(
                            tooltip: '清除',
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: context.neutral(0.45),
                            ),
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
                        color: AppColors.accent.withValues(alpha: 0.26),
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
                        width: 44,
                        height: 44,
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
        ),
      ],
    );
  }

  Widget _buildTypeTab(String type) {
    final app = context.watch<AppState>();
    final hasRegistry = app.sources.isNotEmpty;
    final supported = _supportedSources(type);
    final Widget body;
    if (hasRegistry && supported.isEmpty) {
      final label = type == 'album'
          ? '专辑'
          : type == 'playlist'
          ? '歌单'
          : '歌曲';
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SectionCard(
              child: EmptyState(
                icon: Icons.tune_rounded,
                title: '当前没有支持${label}搜索的音源',
                subtitle: '已启用的音源都不实现${label}搜索。可以换一个搜索类型，或到「设置 → 音源」开启支持的平台。',
                action: FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsPage()),
                  ),
                  child: const Text('去音源设置'),
                ),
              ),
            ),
          ),
        ),
      );
    } else if (_lastQuery.isEmpty) {
      body = _buildLanding();
    } else if (_parsingLink) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: SectionCard(
          child: Column(
            children: [
              const SizedBox(height: 20),
              const LinearProgressIndicator(minHeight: 3),
              const SizedBox(height: 16),
              Text(
                '正在解析链接…',
                style: TextStyle(fontSize: 12.5, color: context.neutral(0.5)),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      );
    } else if (_errors[type] != null) {
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SectionCard(
              child: EmptyState(
                icon: Icons.cloud_off_rounded,
                title: '搜索失败',
                subtitle: _errors[type],
                action: FilledButton(
                  onPressed: () => _searchType(type),
                  child: const Text('重试'),
                ),
              ),
            ),
          ),
        ),
      );
    } else {
      final response = _results[type];
      body = response == null || _loadingTypes.contains(type)
          ? _SearchResultsSkeleton(type: type)
          : (type == 'song'
                ? _buildSongResults(response)
                : _buildListResults(response, type));
    }
    if (!hasRegistry) return body;
    final selected = _selectedForType(type, supported);
    final horizontal = MediaQuery.sizeOf(context).width < 560 ? 16.0 : 24.0;
    return Column(
      children: [
        if (supported.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 2),
            child: SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: supported.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final source = supported[index];
                  final active = selected.contains(source.id);
                  return ChoiceChip(
                    label: Text(source.name),
                    selected: active,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _toggleSourceFilter(type, source.id),
                  );
                },
              ),
            ),
          ),
        Expanded(child: body),
      ],
    );
  }

  Widget _buildLanding() {
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width < 560 ? 16.0 : 24.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 120),
      physics: const BouncingScrollPhysics(),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.accent.withValues(alpha: 0.16),
                AppColors.accentAlt.withValues(alpha: 0.08),
                Theme.of(context).colorScheme.surfaceContainerLow
                    .withValues(alpha: 0.9),
              ],
            ),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.18)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.waves_rounded,
                      color: AppColors.accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'SOUND ISLE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                      color: AppColors.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '\u5728\u58f0\u5c7f\u91cc\u5bfb\u627e',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '\u8de8\u5168\u90e8\u97f3\u6e90\u641c\u7d22\u6b4c\u66f2\u3001\u6b4c\u624b\u3001\u4e13\u8f91\u6216\u6b4c\u5355\uff0c\u4e5f\u53ef\u4ee5\u76f4\u63a5\u7c98\u8d34\u5206\u4eab\u94fe\u63a5\u3002',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: context.neutral(0.56),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.music_note_rounded, size: 16),
                    label: const Text('\u641c\u6b4c\u66f2'),
                    onPressed: () {
                      _tabController.animateTo(0);
                      focusSearch();
                    },
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.queue_music_rounded, size: 16),
                    label: const Text('\u641c\u6b4c\u5355'),
                    onPressed: () {
                      _tabController.animateTo(1);
                      focusSearch();
                    },
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.album_rounded, size: 16),
                    label: const Text('\u641c\u4e13\u8f91'),
                    onPressed: () {
                      _tabController.animateTo(2);
                      focusSearch();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (context.watch<AppState>().sources.isNotEmpty) ...[
          const _SearchSourceStatusCard(),
          const SizedBox(height: 14),
        ],
        if (_history.isNotEmpty) ...[
          SectionCard(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const _CardTitle(
                      icon: Icons.history_rounded,
                      title: '最近搜索',
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _clearHistory,
                      child: Text(
                        '清空',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.45),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in _history)
                      _SearchChip(
                        label: item,
                        icon: Icons.history_rounded,
                        onTap: () {
                          _controller.text = item;
                          _submit(item);
                        },
                        onDelete: () => _removeHistory(item),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (context.read<AppState>().sources.isEmpty ||
            context.read<AppState>().enabledSources.any((s) => s.parseLink))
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
              border: Border.all(
                color: AppColors.accent.withValues(alpha: 0.2),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(
                    Icons.link_rounded,
                    size: 19,
                    color: AppColors.accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '粘贴链接直达',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '支持网易云、QQ 音乐、酷狗、酷我、B 站等平台的歌曲、歌单或专辑链接。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: context.neutral(0.58),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  void _loadMore() {
    setState(() => _visibleCount += 20);
  }

  List<String> _sourcePriority() {
    try {
      return context
          .read<AppState>()
          .enabledSources
          .map((e) => e.id)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Widget _buildSongResults(SearchResponse response) {
    final rawTotal = response.groups.fold<int>(
      0,
      (sum, g) => sum + g.songs.length,
    );
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width < 560 ? 16.0 : 24.0;
    if (rawTotal == 0) {
      final errors = response.groups
          .where((g) => g.error.isNotEmpty)
          .map((g) => '${g.name.isEmpty ? g.source : g.name}：${g.error}')
          .toSet()
          .join('\n');
      return ListView(
        padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 120),
        children: [
          _SourceStatusPanel(
            response: response,
            kind: 'song',
            onRetryFailed: () => _retryFailedSources('song'),
            retrying: _retryingTypes.contains('song'),
          ),
          const SizedBox(height: 14),
          SectionCard(
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: '没有找到「$_lastQuery」',
              subtitle: errors.isNotEmpty ? errors : '换个关键词或切换更多音乐源试试',
            ),
          ),
        ],
      );
    }
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SourceStatusPanel(
                  response: response,
                  kind: 'song',
                  onRetryFailed: () => _retryFailedSources('song'),
                  retrying: _retryingTypes.contains('song'),
                ),
                const SizedBox(height: 12),
                _ResultsToolbar(
                  summary: _songSummary(response, rawTotal),
                  bySource: _bySource,
                  onChanged: (value) => setState(() => _bySource = value),
                ),
              ],
            ),
          ),
        ),
        if (_bySource)
          ..._rawSongSlivers(response, horizontal)
        else
          ..._aggregatedSongSlivers(response, rawTotal, horizontal),
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  String _songSummary(SearchResponse response, int rawTotal) {
    final withSongs = response.groups.where((g) => g.songs.isNotEmpty).length;
    final failed = response.groups
        .where((g) => g.error.isNotEmpty && g.songs.isEmpty)
        .length;
    final failedSuffix = failed > 0 ? ' · $failed 个源失败' : '';
    return '共 $rawTotal 首原始结果 · 命中 $withSongs 个平台$failedSuffix · ${response.tookMs}ms';
  }

  List<Widget> _aggregatedSongSlivers(
    SearchResponse response,
    int rawTotal,
    double horizontal,
  ) {
    final aggregated = aggregateSearchResults(
      response,
      query: _lastQuery,
      priority: _sourcePriority(),
    );
    if (aggregated.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          sliver: SliverToBoxAdapter(
            child: SectionCard(
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: '没有可聚合的结果',
                subtitle: '可以切换到「按来源」查看全部 $rawTotal 首原始结果。',
                action: OutlinedButton(
                  onPressed: () => setState(() => _bySource = true),
                  child: const Text('按来源查看'),
                ),
              ),
            ),
          ),
        ),
      ];
    }
    final visible = aggregated.take(_visibleCount).toList();
    final songs = visible.map((e) => e.song).toList();
    final hasMore = aggregated.length > visible.length;
    return [
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: horizontal),
        sliver: SliverToBoxAdapter(
          child: SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Column(
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 72,
                      endIndent: 12,
                      color: context.subtleBorder.withValues(alpha: 0.55),
                    ),
                  _AggregatedSongRow(entry: visible[i], index: i, songs: songs),
                ],
              ],
            ),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
          child: Center(
            child: hasMore
                ? OutlinedButton.icon(
                    onPressed: _loadMore,
                    icon: const Icon(Icons.expand_more_rounded, size: 17),
                    label: Text(
                      '加载更多（还有 ${aggregated.length - visible.length} 组）',
                    ),
                  )
                : Text(
                    '已显示全部 ${aggregated.length} 组聚合结果 · 覆盖 $rawTotal 首原始结果',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.42),
                    ),
                  ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _rawSongSlivers(SearchResponse response, double horizontal) {
    final sourceGroups = response.groups
        .where((g) => g.songs.isNotEmpty || g.error.isNotEmpty)
        .toList();
    return [
      for (final group in sourceGroups)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
          sliver: SliverToBoxAdapter(
            child: _RawSongGroupCard(
              group: group,
              onPlay: (index) => playSongList(context, group.songs, index),
            ),
          ),
        ),
    ];
  }

  Widget _buildListResults(SearchResponse response, String type) {
    final groups = response.groups
        .where((g) => g.playlists.isNotEmpty || g.error.isNotEmpty)
        .toList();
    final total = response.groups.fold<int>(
      0,
      (sum, g) => sum + g.playlists.length,
    );
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width < 560 ? 16.0 : 24.0;
    final label = type == 'album' ? '专辑' : '歌单';
    if (total == 0) {
      final errors = groups
          .where((g) => g.error.isNotEmpty)
          .map((g) => '${g.name.isEmpty ? g.source : g.name}：${g.error}')
          .toSet()
          .join('\n');
      return ListView(
        padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 120),
        children: [
          _SourceStatusPanel(
            response: response,
            kind: type,
            onRetryFailed: () => _retryFailedSources(type),
            retrying: _retryingTypes.contains(type),
          ),
          const SizedBox(height: 14),
          SectionCard(
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: '没有找到相关$label',
              subtitle: errors.isNotEmpty ? errors : '换个关键词或切换更多音乐源试试',
            ),
          ),
        ],
      );
    }
    final withResults = response.groups
        .where((g) => g.playlists.isNotEmpty)
        .length;
    final failed = response.groups
        .where((g) => g.error.isNotEmpty && g.playlists.isEmpty)
        .length;
    final summary =
        '共 $total 个$label原始结果 · 命中 $withResults 个平台${failed > 0 ? ' · $failed 个源失败' : ''} · ${response.tookMs}ms';
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 1180
            ? 6
            : width >= 940
            ? 5
            : width >= 700
            ? 4
            : width >= 460
            ? 3
            : 2;
        const spacing = 14.0;
        final horizontalInset = width < 560 ? 16.0 : 24.0;
        final tileWidth =
            (width - horizontalInset * 2 - spacing * (columns - 1)) / columns;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                horizontalInset,
                12,
                horizontalInset,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SourceStatusPanel(
                      response: response,
                      kind: type,
                      onRetryFailed: () => _retryFailedSources(type),
                      retrying: _retryingTypes.contains(type),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      summary,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.48),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            for (final group in groups)
              if (group.playlists.isNotEmpty) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalInset,
                    16,
                    horizontalInset,
                    10,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _SourceGroupHeader(
                      group: group,
                      countLabel: '${group.playlists.length} 个$label',
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalInset),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: spacing,
                      mainAxisSpacing: 18,
                      childAspectRatio: tileWidth / (tileWidth + 62),
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final playlist = group.playlists[index];
                      return HoverLift(
                        child: PlaylistCard(
                          playlist: playlist,
                          width: tileWidth,
                          onTap: () =>
                              openPlaylist(context, playlist, type: type),
                        ),
                      );
                    }, childCount: group.playlists.length),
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
