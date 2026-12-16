import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_state.dart';
import '../../core/local_grouping.dart';
import '../../core/models.dart';
import '../../core/platform_actions.dart';
import '../../core/player_controller.dart';
import '../../core/storage_bridge.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/m3u_export.dart';
import '../widgets/m3u_import.dart';
import '../widgets/pills.dart';
import '../widgets/download_tile.dart';
import '../widgets/song_table.dart';
import '../widgets/song_tile.dart';
import 'collection_page.dart';
import 'duplicates_page.dart';
import 'history_page.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 4,
    vsync: this,
  );

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final favoriteCount = app.favorites?.songs.length ?? 0;
    final desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop;
    final wide = usesDesktopShell(context);
    final tabs = _tabs(app, favoriteCount, desktop: desktop, segmented: wide);
    return Scaffold(
      // The wide shell already prints the destination in its top bar, so the
      // library draws its own heading instead of a second AppBar. The phone
      // shell gets the same large-title collapsing header as the other tabs.
      body: wide
          ? ContentFrame(
              maxWidth: kHomeMaxWidth,
              child: Column(
                children: [
                  _wideHeader(app, tabs),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _LocalTab(onOpenSearch: widget.onOpenSearch),
                        _FavoritesTab(onOpenSearch: widget.onOpenSearch),
                        _CollectionsTab(onOpenSearch: widget.onOpenSearch),
                        _DownloadsTab(onOpenSearch: widget.onOpenSearch),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : NestedScrollView(
              // 榜单/歌单是顶层单滚动流，header 天然跟随内容收起；这里四个
              // 子 tab 各有自己的滚动体，必须交给 NestedScrollView 统一协调，
              // 否则内层吃掉滚动手势，大标题永远收不起来。
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                LargeTitleBar(
                  title: '曲库',
                  actions: [
                    IconButton(
                      tooltip: '收听记录',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const HistoryPage()),
                      ),
                      icon: const Icon(Icons.history_rounded),
                    ),
                    IconButton(
                      tooltip: '搜索',
                      onPressed: widget.onOpenSearch,
                      icon: const Icon(Icons.search_rounded),
                    ),
                    const SizedBox(width: 6),
                  ],
                  // tab 条不能放进 LargeTitleBar 的 bottom：SliverAppBar.large
                  // 一旦收到 bottom 就把大标题的 28px 底部留白清零，标题会比
                  // 榜单/歌单低一截。独立 pinned sliver 既保住留白又保持钉住。
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _TabStripDelegate(tabs),
                ),
              ],
              body: ContentFrame(
                maxWidth: kHomeMaxWidth,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _LocalTab(onOpenSearch: widget.onOpenSearch),
                    _FavoritesTab(onOpenSearch: widget.onOpenSearch),
                    _CollectionsTab(onOpenSearch: widget.onOpenSearch),
                    _DownloadsTab(onOpenSearch: widget.onOpenSearch),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _wideHeader(AppState app, Widget tabs) {
    final stats = [
      '${app.localSongs.length} 首本地歌曲',
      '${app.favorites?.songs.length ?? 0} 首喜欢',
      '${app.collections.length} 个歌单',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '曲库',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      stats,
                      style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
                    ),
                  ],
                ),
              ),
              // 收听记录 lost its home-page card, so it lives here next to the
              // library tabs on desktop.
              IconButton(
                tooltip: '收听记录',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const HistoryPage()),
                ),
                icon: Icon(
                  Icons.history_rounded,
                  size: 19,
                  color: context.neutral(0.55),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Align(alignment: Alignment.centerLeft, child: tabs),
        ],
      ),
    );
  }

  /// Tabs are a segmented control in the wide shell and an underlined tab row
  /// on narrow windows.
  Widget _tabs(
    AppState app,
    int favoriteCount, {
    required bool desktop,
    required bool segmented,
  }) {
    return TabBar(
      controller: _tabController,
      // Segments hug their labels; the narrow tab row scrolls on phones.
      isScrollable: segmented ? true : !desktop,
      tabAlignment: segmented
          ? TabAlignment.start
          : (desktop ? TabAlignment.fill : TabAlignment.start),
      indicatorSize: segmented
          ? TabBarIndicatorSize.tab
          : TabBarIndicatorSize.label,
      indicator: segmented
          ? BoxDecoration(
              color: context.neutral(0.08),
              borderRadius: BorderRadius.circular(8),
            )
          : null,
      indicatorPadding: EdgeInsets.zero,
      splashFactory: segmented ? NoSplash.splashFactory : null,
      overlayColor: segmented
          ? const WidgetStatePropertyAll(Colors.transparent)
          : null,
      dividerColor: Colors.transparent,
      labelColor: Theme.of(context).colorScheme.onSurface,
      unselectedLabelColor: context.neutral(segmented ? 0.45 : 0.42),
      labelStyle: TextStyle(
        fontSize: segmented ? 12.5 : 13,
        fontWeight: segmented ? FontWeight.w600 : FontWeight.w700,
      ),
      unselectedLabelStyle: TextStyle(
        fontSize: segmented ? 12.5 : 13,
        fontWeight: FontWeight.w500,
      ),
      labelPadding: segmented
          ? const EdgeInsets.symmetric(horizontal: 14)
          : null,
      tabs: [
        Tab(
          height: segmented ? 30 : null,
          text: '本地 ${app.localSongs.length}',
        ),
        Tab(height: segmented ? 30 : null, text: '喜欢 $favoriteCount'),
        Tab(height: segmented ? 30 : null, text: '歌单 ${app.collections.length}'),
        Tab(height: segmented ? 30 : null, text: '下载'),
      ],
    );
  }
}

class _LocalTab extends StatefulWidget {
  const _LocalTab({required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  State<_LocalTab> createState() => _LocalTabState();
}

class _LocalTabState extends State<_LocalTab> {
  bool _selecting = false;
  final Set<String> _selected = {};
  LocalGroupMode _groupMode = LocalGroupMode.none;
  LocalSortMode _sortMode = LocalSortMode.added;
  final Set<String> _expandedGroups = {};

  final TextEditingController _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';

  static const _sortKey = 'local_sort_v1';

  @override
  void initState() {
    super.initState();
    _loadSortMode();
  }

  Future<void> _loadSortMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_sortKey);
      if (!mounted || stored == null) return;
      final mode = LocalSortMode.values.firstWhere(
        (value) => value.name == stored,
        orElse: () => LocalSortMode.added,
      );
      setState(() => _sortMode = mode);
    } catch (_) {
      // A missing or broken preference just keeps the default order.
    }
  }

  Future<void> _setSortMode(LocalSortMode mode) async {
    setState(() => _sortMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sortKey, mode.name);
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Song> _selectedSongs(List<Song> songs) =>
      songs.where((song) => _selected.contains(song.key)).toList();

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchController.clear();
      }
    });
  }

  void _clearSearch() {
    setState(() {
      _searching = false;
      _query = '';
      _searchController.clear();
    });
  }

  void _setGroupMode(LocalGroupMode mode) {
    setState(() {
      _groupMode = mode;
      _expandedGroups.clear();
    });
  }

  void _toggleGroup(SongGroup group) {
    setState(() {
      final keys = group.songs.map((song) => song.key).toList();
      if (keys.every(_selected.contains)) {
        _selected.removeAll(keys);
      } else {
        _selected.addAll(keys);
      }
    });
  }

  void _toggleExpanded(SongGroup group) {
    setState(() {
      if (!_expandedGroups.remove(group.key)) _expandedGroups.add(group.key);
    });
  }

  void _enterSelection([Song? song]) {
    setState(() {
      _selecting = true;
      // Selection works on the complete library; leaving the search filter
      // active would make "全选" mean something different from what is shown.
      _searching = false;
      _query = '';
      _searchController.clear();
      if (song != null) _selected.add(song.key);
    });
  }

  void _exitSelection() {
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggle(Song song) {
    setState(() {
      if (!_selected.remove(song.key)) _selected.add(song.key);
    });
  }

  Future<void> _importFromMusic(AppState app) async {
    try {
      final summary = await app.importExportedMusic();
      if (!mounted) return;
      if (summary == null) {
        showAppSnack(context, '当前平台不支持从系统音乐目录导入');
      } else {
        showAppSnack(context, summary.message);
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  Future<void> _deleteSelected(
    AppState app,
    PlayerController player,
    List<Song> picked,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 ${picked.length} 首本地文件'),
        content: const Text(
          '确定从磁盘删除选中的歌曲吗？此操作无法撤销。\n\n'
          '会删除实际音频文件及同名歌词/封面，包括系统 Music 目录中的原文件。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      if (picked.any((song) => song.key == player.current?.key)) {
        await player.pause();
      }
      final deleted = await app.deleteLocalSongs(picked);
      if (!mounted) return;
      _exitSelection();
      showAppSnack(
        context,
        deleted == picked.length
            ? '已删除 $deleted 首本地歌曲'
            : '已删除 $deleted 首，${picked.length - deleted} 首失败',
      );
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final allSongs = app.localSongs;
    final songs = sortLocalSongs(filterLocalSongs(allSongs, _query), _sortMode);
    final picked = _selectedSongs(songs);
    final allSelected = songs.isNotEmpty && picked.length == songs.length;
    final wide = usesDesktopShell(context);
    // The phone shell pins only the large title and the tab strip; everything
    // below them scrolls as one flow, so the toolbar and chips no longer eat
    // half the viewport. The wide shell keeps the fixed column layout.
    final middle = wide
        ? <Widget>[
            if (_selecting)
              _selectionToolbar(songs, picked, allSelected)
            // 空库不画工具条：那一行只会写「0 首歌曲」，和下面的空态重复一遍，
            // 还把动作并排摆两处。标题、计数、入口全部交给空态自己说。
            else if (allSongs.isNotEmpty)
              _wideBar(app, allSongs, songs),
            Expanded(
              child: allSongs.isEmpty
                  ? (app.scanning ? _scanningState() : _emptyLibrary())
                  : songs.isEmpty
                  ? _emptySearch(allSongs.length)
                  : _groupMode == LocalGroupMode.none
                  ? _songTable(songs, player)
                  : _groupedList(songs, player),
            ),
            if (_selecting) _batchBar(app, player, picked),
          ]
        : <Widget>[
            if (_selecting) _selectionToolbar(songs, picked, allSelected),
            Expanded(
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  if (!_selecting && allSongs.isNotEmpty) ...[
                    SliverToBoxAdapter(child: _phoneToolbar(app, songs)),
                    SliverToBoxAdapter(child: _modeChips()),
                  ],
                  if (_searching) SliverToBoxAdapter(child: _searchField()),
                  ..._contentSlivers(allSongs, songs, player),
                ],
              ),
            ),
            if (_selecting) _batchBar(app, player, picked),
          ];
    return RefreshIndicator(
      onRefresh: app.refreshLibrary,
      child: Column(children: middle),
    );
  }

  /// Sliver version of the local list body, so the phone layout can keep the
  /// toolbar and chips in the same scroll flow as the rows.
  List<Widget> _contentSlivers(
    List<Song> allSongs,
    List<Song> songs,
    PlayerController player,
  ) {
    if (allSongs.isEmpty) {
      final scanning = context.read<AppState>().scanning;
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: scanning ? _scanningState() : _emptyLibrary(),
        ),
      ];
    }
    if (songs.isEmpty) {
      return [
        SliverFillRemaining(hasScrollBody: false, child: _emptySearch(allSongs.length)),
      ];
    }
    if (_groupMode == LocalGroupMode.none) {
      return [
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 130),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: songListColumns(context),
              mainAxisExtent: kSongRowExtent,
              crossAxisSpacing: 8,
            ),
            itemCount: songs.length,
            itemBuilder: (context, index) => _songTile(
              song: songs[index],
              queue: songs,
              index: index,
              player: player,
            ),
          ),
        ),
      ];
    }
    final groups = groupLocalSongs(
      songs,
      _groupMode,
      ratings: context.read<AppState>().ratings,
    );
    final app = context.read<AppState>();
    final playingKey = player.current?.key;
    final rows = <Object>[];
    for (final group in groups) {
      rows.add(group);
      final expanded = _selecting || _expandedGroups.contains(group.key);
      if (expanded) {
        for (var i = 0; i < group.songs.length; i++) {
          rows.add(_GroupedSong(group.songs[i], i));
        }
      }
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 130),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            final row = rows[index];
            if (row is SongGroup) {
              final expanded = _selecting || _expandedGroups.contains(row.key);
              return _GroupHeader(
                title: row.title,
                subtitle: row.subtitle.isEmpty
                    ? '${row.songs.length} 首'
                    : '${row.subtitle} · ${row.songs.length} 首',
                total: row.songs.length,
                selectedCount: row.songs
                    .where((song) => _selected.contains(song.key))
                    .length,
                expanded: expanded,
                selecting: _selecting,
                onTap: _selecting
                    ? () => _toggleGroup(row)
                    : () => _toggleExpanded(row),
                onPlay: _selecting
                    ? null
                    : () => playSongList(context, row.songs, 0),
              );
            }
            final entry = row as _GroupedSong;
            final song = entry.song;
            final selected = _selecting
                ? _selected.contains(song.key)
                : playingKey == song.key;
            return SongTableRow(
              song: song,
              index: entry.index,
              coverUrl: app.api.coverUrl(song.cover, source: song.source),
              selected: selected,
              selecting: _selecting,
              playing: !_selecting && player.playing && playingKey == song.key,
              showSize: true,
              showRating: true,
              onTap: _selecting
                  ? () => _toggle(song)
                  : () => playSongList(context, songs, songs.indexOf(song)),
              onLongPress: _selecting ? null : () => _enterSelection(song),
              onMore: () => showSongActions(context, song),
            );
          }, childCount: rows.length),
        ),
      ),
    ];
  }

  /// 首次扫描会有一段空窗：库为空不代表没有音乐，只显示空态会让人误判。
  Widget _scanningState() {
    return EmptyState(
      icon: Icons.sync_rounded,
      title: '正在扫描本地音乐…',
      subtitle: '扫描完成后歌曲会出现在这里',
      action: const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  Widget _emptyLibrary() {
    final app = context.read<AppState>();
    return EmptyState(
      icon: Icons.folder_open_rounded,
      title: '还没有本地音乐',
      subtitle: StorageBridge.supported
          ? '从歌曲菜单下载，或把之前保存在 Music/声屿 的歌曲导回来'
          : canOpenDirectories
          ? '把音频放进系统 Music 目录或下载目录，然后点「重新扫描」即可入库'
          : '从歌曲菜单下载后，文件会保存到下载目录并自动出现在这里',
      action: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          FilledButton(
            onPressed: widget.onOpenSearch,
            child: const Text('去搜索音乐'),
          ),
          if (StorageBridge.supported)
            OutlinedButton(
              onPressed: app.importingExported
                  ? null
                  : () => _importFromMusic(app),
              child: Text(
                app.importingExported ? '导入中…' : '从 Music/声屿 导入',
              ),
            ),
          OutlinedButton.icon(
            onPressed: app.scanning ? null : () => _rescanFromEmpty(app),
            icon: app.scanning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('重新扫描'),
          ),
          if (canOpenDirectories)
            OutlinedButton.icon(
              onPressed: () => openInFileManager(
                context,
                app.settings.downloadDir,
              ),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('打开音乐目录'),
            ),
        ],
      ),
    );
  }

  Widget _emptySearch(int total) {
    return EmptyState(
      icon: Icons.search_off_rounded,
      title: '没有匹配的歌曲',
      subtitle: '换个关键词，或清除搜索查看全部 $total 首',
      action: OutlinedButton(
        onPressed: _clearSearch,
        child: const Text('清除搜索'),
      ),
    );
  }


  /// 空态里的「重新扫描」：库是空的，扫描就是唯一的自救动作，值得一个按钮。
  Future<void> _rescanFromEmpty(AppState app) async {
    try {
      await app.rescanLibrary();
      if (mounted) {
        showAppSnack(context, '扫描完成，共 ${app.localSongs.length} 首');
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  Widget _wideBar(AppState app, List<Song> allSongs, List<Song> visible) {
    final sorting = _sortMode;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Row(
        children: [
          SizedBox(
            width: 340,
            child: _groupPills(),
          ),
          const Spacer(),
          SizedBox(
            width: 220,
            height: 30,
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: '在音乐库中搜索',
                hintStyle: TextStyle(
                  fontSize: 12.5,
                  color: context.neutral(0.34),
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 15,
                  color: context.neutral(0.38),
                ),
                prefixIconConstraints: const BoxConstraints(minWidth: 32),
                suffixIcon: _query.isEmpty
                    ? null
                    : InkWell(
                        onTap: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: context.neutral(0.4),
                        ),
                      ),
                suffixIconConstraints: const BoxConstraints(minWidth: 26),
                filled: true,
                fillColor: context.neutral(0.05),
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: context.neutral(0.07)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: context.neutral(0.07)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: AppColors.accent.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<LocalSortMode>(
            tooltip: '排序方式',
            initialValue: sorting,
            onSelected: _setSortMode,
            position: PopupMenuPosition.under,
            itemBuilder: (context) => [
              for (final mode in LocalSortMode.values)
                PopupMenuItem<LocalSortMode>(
                  value: mode,
                  height: 36,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: mode == sorting
                            ? const Icon(Icons.check_rounded, size: 15)
                            : null,
                      ),
                      Text(
                        localSortLabel(mode),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
            ],
            child: _Pill(
              child: Row(
                children: [
                  Icon(
                    Icons.sort_rounded,
                    size: 14,
                    color: context.neutral(0.45),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    localSortLabel(sorting),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.neutral(0.7),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 15,
                    color: context.neutral(0.35),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          PopupMenuButton<String>(
            tooltip: '更多',
            position: PopupMenuPosition.under,
            onSelected: (value) {
              switch (value) {
                case 'play':
                  playSongList(context, visible, 0);
                case 'import-m3u':
                  unawaited(importM3UAsPlaylist(context));
                case 'm3u':
                  // Exports what is on screen (search + sort applied), which is
                  // what "this list" means to the person looking at it.
                  unawaited(
                    exportSongsAsM3U(
                      context,
                      name: '曲库 ${visible.length} 首',
                      songs: visible,
                    ),
                  );
                case 'dupes':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DuplicatesPage()),
                  );
                case 'folder':
                  openInFileManager(context, app.settings.downloadDir);
                case 'import':
                  _importFromMusic(app);
                case 'scan':
                  unawaited(_rescan(app));
                case 'select':
                  _enterSelection();
              }
            },
            itemBuilder: (context) => [
              if (visible.isNotEmpty)
                const PopupMenuItem(
                  value: 'play',
                  height: 38,
                  child: _MenuRow(icon: Icons.play_arrow_rounded, label: '播放全部'),
                ),
              const PopupMenuItem(
                value: 'import-m3u',
                height: 38,
                child: _MenuRow(
                  icon: Icons.playlist_play_rounded,
                  label: '从 m3u 导入歌单',
                ),
              ),
              if (visible.isNotEmpty)
                const PopupMenuItem(
                  value: 'm3u',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.playlist_add_rounded,
                    label: '另存为 m3u 播放列表',
                  ),
                ),
              if (canOpenDirectories)
                const PopupMenuItem(
                  value: 'folder',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.folder_open_rounded,
                    label: '打开本地音乐目录',
                  ),
                ),
              if (StorageBridge.supported)
                PopupMenuItem(
                  value: 'import',
                  height: 38,
                  enabled: !app.importingExported,
                  child: const _MenuRow(
                    icon: Icons.library_music_rounded,
                    label: '从 Music/声屿 导入',
                  ),
                ),
              PopupMenuItem(
                value: 'scan',
                height: 38,
                enabled: !app.scanning,
                child: const _MenuRow(
                  icon: Icons.refresh_rounded,
                  label: '重新扫描',
                ),
              ),
              if (allSongs.isNotEmpty)
                const PopupMenuItem(
                  value: 'dupes',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.copy_all_rounded,
                    label: '查找重复歌曲',
                  ),
                ),
              if (allSongs.isNotEmpty)
                const PopupMenuItem(
                  value: 'select',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.checklist_rounded,
                    label: '批量管理',
                  ),
                ),
            ],
            child: _Pill(
              padded: false,
              child: SizedBox(
                width: 30,
                height: 30,
                child: Icon(
                  Icons.more_horiz_rounded,
                  size: 17,
                  color: context.neutral(0.55),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (visible.isNotEmpty)
            FilledButton.icon(
              onPressed: () => playSongList(context, visible, 0),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 17),
              label: const Text('播放全部'),
            ),
        ],
      ),
    );
  }

  Future<void> _rescan(AppState app) async {
    try {
      await app.rescanLibrary();
      if (mounted) {
        showAppSnack(context, '扫描完成，共 ${app.localSongs.length} 首');
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: TextField(
        controller: _searchController,
        autofocus: true,
        onChanged: (value) => setState(() => _query = value),
        style: const TextStyle(fontSize: 13),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索歌名、歌手、专辑',
          hintStyle: TextStyle(fontSize: 12.5, color: context.neutral(0.32)),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 18,
            color: context.neutral(0.38),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 38),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: context.neutral(0.45),
                  ),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: context.neutral(0.05),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: context.neutral(0.07)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: context.neutral(0.07)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(
              color: AppColors.accent.withValues(alpha: 0.5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeChips() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: _groupPills(),
    );
  }

  /// 分组切换统一走歌单页同款 [PillRow]，两端共用一套选择逻辑。
  Widget _groupPills() {
    return PillRow(
      items: const [
        PillItem('none', '歌曲'),
        PillItem('artist', '歌手'),
        PillItem('album', '专辑'),
        PillItem('folder', '文件夹'),
        PillItem('rating', '评分'),
      ],
      selected: _groupMode.name,
      onSelect: (id) => _setGroupMode(
        LocalGroupMode.values.firstWhere((mode) => mode.name == id),
      ),
    );
  }

  Widget _songTable(List<Song> songs, PlayerController player) {
    final app = context.read<AppState>();
    final playingKey = player.current?.key;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SongTableHeader(
          selecting: _selecting,
          showSize: true,
          showRating: true,
        ),
        Expanded(
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.only(bottom: 130),
            itemCount: songs.length,
            itemExtent: 48,
            itemBuilder: (context, index) {
              final song = songs[index];
              final selected = _selecting
                  ? _selected.contains(song.key)
                  : playingKey == song.key;
              return SongTableRow(
                song: song,
                index: index,
                coverUrl: app.api.coverUrl(song.cover, source: song.source),
                selected: selected,
                selecting: _selecting,
                playing: !_selecting && player.playing && playingKey == song.key,
                onTap: _selecting
                    ? () => _toggle(song)
                    : () => playSongList(context, songs, index),
                onLongPress: _selecting ? null : () => _enterSelection(song),
                onMore: () => showSongActions(context, song),
                showSize: true,
                showRating: true,
              );
            },
          ),
        ),
      ],
    );
  }

  /// Artists, albums and folders share one table with collapsible headers, so
  /// a grouped view looks exactly like the flat song list instead of switching
  /// to a different row widget.
  Widget _groupedList(List<Song> songs, PlayerController player) {
    final groups = groupLocalSongs(
      songs,
      _groupMode,
      ratings: context.read<AppState>().ratings,
    );
    final app = context.read<AppState>();
    final playingKey = player.current?.key;
    final rows = <Object>[];
    for (final group in groups) {
      rows.add(group);
      final expanded = _selecting || _expandedGroups.contains(group.key);
      if (expanded) {
        for (var i = 0; i < group.songs.length; i++) {
          rows.add(_GroupedSong(group.songs[i], i));
        }
      }
    }
    // No column header here: the rows are groups, not songs, so a header would
    // describe columns that are not on screen.
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 130),
      itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row is SongGroup) {
                final expanded =
                    _selecting || _expandedGroups.contains(row.key);
                return _GroupHeader(
                  title: row.title,
                  subtitle: row.subtitle.isEmpty
                      ? '${row.songs.length} 首'
                      : '${row.subtitle} · ${row.songs.length} 首',
                  total: row.songs.length,
                  selectedCount: row.songs
                      .where((song) => _selected.contains(song.key))
                      .length,
                  expanded: expanded,
                  selecting: _selecting,
                  onTap: _selecting
                      ? () => _toggleGroup(row)
                      : () => _toggleExpanded(row),
                  onPlay: _selecting
                      ? null
                      : () => playSongList(context, row.songs, 0),
                );
              }
              final entry = row as _GroupedSong;
              final song = entry.song;
              final selected = _selecting
                  ? _selected.contains(song.key)
                  : playingKey == song.key;
              return SongTableRow(
                song: song,
                index: entry.index,
                coverUrl: app.api.coverUrl(song.cover, source: song.source),
                selected: selected,
                selecting: _selecting,
                playing: !_selecting && player.playing && playingKey == song.key,
                showSize: true,
                showRating: true,
                onTap: _selecting
                    ? () => _toggle(song)
                    : () => playSongList(context, songs, songs.indexOf(song)),
                onLongPress: _selecting ? null : () => _enterSelection(song),
                onMore: () => showSongActions(context, song),
              );
      },
    );
  }

  Widget _songTile({
    required Song song,
    required List<Song> queue,
    required int index,
    required PlayerController player,
    bool indented = false,
  }) {
    final selected = _selecting
        ? _selected.contains(song.key)
        : player.current?.key == song.key;
    final tile = SongTile(
      song: song,
      queue: queue,
      index: index,
      dense: true,
      showSource: false,
      selected: selected,
      playing: !_selecting && player.playing && player.current?.key == song.key,
      onTap: _selecting ? () => _toggle(song) : null,
      onLongPress: _selecting ? null : () => _enterSelection(song),
      trailing: _selecting
          ? Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? AppColors.accent : context.neutral(0.28),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${index + 1}',
                  style: TextStyle(fontSize: 11, color: context.neutral(0.25)),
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
    if (!indented) return tile;
    return Padding(padding: const EdgeInsets.only(left: 10), child: tile);
  }

  /// 手机端工具条：一行动作（播放全部 / 搜索 / 排序 / 更多）加分组胶囊。
  /// 「已下载到本地」标题行删掉了——它和页面头部、空态重复，还把内容往下推。
  Widget _phoneToolbar(AppState app, List<Song> visible) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
      child: Row(
        children: [
          FilledButton.icon(
            onPressed: visible.isEmpty
                ? null
                : () => playSongList(context, visible, 0),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 17),
            label: Text('播放全部 ${visible.length}'),
          ),
          const Spacer(),
          IconButton(
            tooltip: _searching ? '关闭搜索' : '搜索本地音乐',
            visualDensity: VisualDensity.compact,
            onPressed: _toggleSearch,
            icon: Icon(
              _searching ? Icons.search_off_rounded : Icons.search_rounded,
              size: 20,
            ),
          ),
          PopupMenuButton<LocalSortMode>(
            tooltip: '排序方式',
            initialValue: _sortMode,
            onSelected: _setSortMode,
            icon: const Icon(Icons.sort_rounded, size: 20),
            itemBuilder: (context) => [
              for (final mode in LocalSortMode.values)
                PopupMenuItem<LocalSortMode>(
                  value: mode,
                  height: 38,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: mode == _sortMode
                            ? const Icon(Icons.check_rounded, size: 17)
                            : null,
                      ),
                      Text(
                        localSortLabel(mode),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            position: PopupMenuPosition.under,
            onSelected: (value) {
              switch (value) {
                case 'import-m3u':
                  unawaited(importM3UAsPlaylist(context));
                case 'm3u':
                  unawaited(
                    exportSongsAsM3U(
                      context,
                      name: '曲库 ${visible.length} 首',
                      songs: visible,
                    ),
                  );
                case 'folder':
                  openInFileManager(context, app.settings.downloadDir);
                case 'import':
                  _importFromMusic(app);
                case 'scan':
                  unawaited(_rescan(app));
                case 'dupes':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DuplicatesPage()),
                  );
                case 'select':
                  _enterSelection();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'import-m3u',
                height: 38,
                child: _MenuRow(
                  icon: Icons.playlist_play_rounded,
                  label: '从 m3u 导入歌单',
                ),
              ),
              if (visible.isNotEmpty)
                const PopupMenuItem(
                  value: 'm3u',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.playlist_add_rounded,
                    label: '另存为 m3u 播放列表',
                  ),
                ),
              if (canOpenDirectories)
                const PopupMenuItem(
                  value: 'folder',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.folder_open_rounded,
                    label: '打开本地音乐目录',
                  ),
                ),
              if (StorageBridge.supported)
                PopupMenuItem(
                  value: 'import',
                  height: 38,
                  enabled: !app.importingExported,
                  child: const _MenuRow(
                    icon: Icons.library_music_rounded,
                    label: '从 Music/声屿 导入',
                  ),
                ),
              PopupMenuItem(
                value: 'scan',
                height: 38,
                enabled: !app.scanning,
                child: const _MenuRow(
                  icon: Icons.refresh_rounded,
                  label: '重新扫描',
                ),
              ),
              if (visible.isNotEmpty)
                const PopupMenuItem(
                  value: 'dupes',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.copy_all_rounded,
                    label: '查找重复歌曲',
                  ),
                ),
              if (visible.isNotEmpty)
                const PopupMenuItem(
                  value: 'select',
                  height: 38,
                  child: _MenuRow(
                    icon: Icons.checklist_rounded,
                    label: '批量管理',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _selectionToolbar(
    List<Song> songs,
    List<Song> picked,
    bool allSelected,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: '退出多选',
            onPressed: _exitSelection,
            icon: const Icon(Icons.close_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              picked.isEmpty ? '请选择歌曲' : '已选 ${picked.length} 首',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: songs.isEmpty
                ? null
                : () => setState(() {
                    if (allSelected) {
                      _selected.clear();
                    } else {
                      _selected.addAll(songs.map((song) => song.key));
                    }
                  }),
            child: Text(allSelected ? '取消全选' : '全选'),
          ),
        ],
      ),
    );
  }

  Widget _batchBar(AppState app, PlayerController player, List<Song> picked) {
    final enabled = picked.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: context.subtleBorder)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 20,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: _BatchAction(
                    icon: Icons.play_arrow_rounded,
                    label: '播放',
                    onTap: enabled
                        ? () {
                            final songs = List<Song>.of(picked);
                            _exitSelection();
                            playSongList(context, songs, 0);
                          }
                        : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.queue_play_next_rounded,
                    label: '加入队列',
                    onTap: enabled
                        ? () {
                            for (final song in picked) {
                              player.addToQueue(song);
                            }
                            _exitSelection();
                            showAppSnack(
                              context,
                              '已加入 ${picked.length} 首到播放队列',
                            );
                          }
                        : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.playlist_add_rounded,
                    label: '加入歌单',
                    onTap: enabled
                        ? () => showAddToCollectionSongs(context, picked)
                        : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.delete_outline_rounded,
                    label: '删除',
                    color: Colors.redAccent,
                    onTap: enabled
                        ? () => _deleteSelected(app, player, picked)
                        : null,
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

/// 曲库手机壳的 tab 条：独立于 LargeTitleBar 的 pinned sliver，高度固定。
/// 不放进 app bar 的 bottom，是为了保住大标题的 28px 底部留白。
class _TabStripDelegate extends SliverPersistentHeaderDelegate {
  const _TabStripDelegate(this.child);

  final Widget child;

  @override
  double get minExtent => 46;

  @override
  double get maxExtent => 46;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _TabStripDelegate oldDelegate) =>
      child != oldDelegate.child;
}

/// Compact 30px pills used by the wide library toolbar.
class _Pill extends StatelessWidget {
  const _Pill({required this.child, this.padded = true});

  final Widget child;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: padded
          ? const EdgeInsets.symmetric(horizontal: 10)
          : EdgeInsets.zero,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.neutral(0.1)),
      ),
      child: Center(widthFactor: 1, child: child),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: context.neutral(0.5)),
        const SizedBox(width: 10),
        Text(label, style: const TextStyle(fontSize: 12.5)),
      ],
    );
  }
}

/// A collapsed/expanded group strip: 34px of quiet type rather than a cover
/// card, so ten artists still fit on one screen.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.title,
    required this.subtitle,
    required this.total,
    required this.selectedCount,
    required this.expanded,
    required this.selecting,
    required this.onTap,
    required this.onPlay,
  });

  final String title;
  final String subtitle;
  final int total;
  final int selectedCount;
  final bool expanded;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.neutral(0.04))),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: 17,
                color: context.neutral(0.35),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selecting && selectedCount > 0
                        ? AppColors.accent
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.32),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    selectedCount == 0
                        ? Icons.radio_button_unchecked_rounded
                        : (selectedCount == total
                              ? Icons.check_circle_rounded
                              : Icons.remove_circle_outline_rounded),
                    size: 18,
                    color: selectedCount == 0
                        ? context.neutral(0.28)
                        : AppColors.accent,
                  ),
                )
              else
                Tooltip(
                  message: '播放这组',
                  child: InkResponse(
                    radius: 14,
                    onTap: onPlay,
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 17,
                        color: AppColors.accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One song inside a group, carrying its position within that group.
class _GroupedSong {
  const _GroupedSong(this.song, this.index);

  final Song song;
  final int index;
}

class _BatchAction extends StatelessWidget {
  const _BatchAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final tint = enabled
        ? (color ?? context.invertedFill)
        : context.neutral(0.24);
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 21, color: tint),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: enabled ? (color ?? context.neutral(0.75)) : tint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FavoritesTab extends StatelessWidget {
  const _FavoritesTab({required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final songs = app.favorites?.songs ?? const <Song>[];
    // The toolbar scrolls with the grid instead of sitting pinned above it.
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: _ListToolbar(
            icon: Icons.favorite_rounded,
            iconColor: AppColors.accentAlt,
            title: '我喜欢的音乐',
            subtitle: '${songs.length} 首歌曲',
            actions: [
              if (songs.isNotEmpty)
                IconButton(
                  tooltip: '播放全部',
                  onPressed: () => playSongList(context, songs, 0),
                  icon: Icon(
                    Icons.play_circle_fill_rounded,
                    size: 28,
                    color: AppColors.accent,
                  ),
                ),
            ],
          ),
        ),
        if (songs.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.favorite_border_rounded,
              title: '还没有喜欢的歌曲',
              subtitle: '播放时点击心形按钮，喜欢的音乐会出现在这里',
              action: FilledButton(
                onPressed: onOpenSearch,
                child: const Text('去搜索音乐'),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 130),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: songListColumns(context),
                mainAxisExtent: kSongRowExtent,
                crossAxisSpacing: 8,
              ),
              itemCount: songs.length,
              itemBuilder: (context, index) {
                final song = songs[index];
                return SongTile(
                  song: song,
                  queue: songs,
                  index: index,
                  dense: true,
                  selected: player.current?.key == song.key,
                  playing:
                      player.playing && player.current?.key == song.key,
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
    );
  }
}

class _CollectionsTab extends StatelessWidget {
  const _CollectionsTab({required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 1000
            ? 6
            : width >= 760
            ? 5
            : width >= 560
            ? 4
            : width >= 400
            ? 3
            : 2;
        const spacing = 14.0;
        final tileWidth = (width - 32 - spacing * (columns - 1)) / columns;
        final collections = app.collections;
        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 10),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '我的歌单',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final name = await askCollectionName(context);
                        if (name == null || name.trim().isEmpty) return;
                        await app.createCollection(name.trim());
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新建'),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 130),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: 18,
                  childAspectRatio: tileWidth / (tileWidth + 52),
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  if (index == collections.length) {
                    return _NewCollectionCard(
                      onTap: () async {
                        final name = await askCollectionName(context);
                        if (name == null || name.trim().isEmpty) return;
                        await app.createCollection(name.trim());
                      },
                    );
                  }
                  final collection = collections[index];
                  return CollectionCard(
                    collection: collection,
                    width: tileWidth,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CollectionPage(id: collection.id),
                      ),
                    ),
                  );
                }, childCount: collections.length + 1),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NewCollectionCard extends StatelessWidget {
  const _NewCollectionCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: context.neutral(0.04),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(
                Icons.add_rounded,
                size: 30,
                color: context.neutral(0.32),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '新建歌单',
            style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
          ),
        ],
      ),
    );
  }
}

class _DownloadsTab extends StatelessWidget {
  const _DownloadsTab({required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tasks = app.downloads;
    final active = tasks
        .where((e) => e.status == 'downloading' || e.status == 'waiting')
        .length;
    final missingAssets = tasks
        .where(
          (e) =>
              e.status == 'done' &&
              !e.repairing &&
              (e.lyricPath.isEmpty || e.coverPath.isEmpty),
        )
        .length;
    return RefreshIndicator(
      onRefresh: app.refreshDownloads,
      // The toolbar scrolls with the task list instead of sitting pinned
      // above it, same as the other tabs.
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          // 空列表时不显示标题工具条：空态自己说明一切，和本地 tab 一致。
          if (tasks.isNotEmpty)
            SliverToBoxAdapter(
              child: _ListToolbar(
                icon: Icons.download_rounded,
                title: active > 0 ? '正在下载 $active 个任务' : '下载任务',
                subtitle: StorageBridge.supported
                    ? '完成后自动保存到系统 Music/声屿'
                    : app.settings.downloadDir,
                actions: [
                  if (missingAssets > 0)
                    IconButton(
                      tooltip: '补全全部歌词/封面',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 19),
                      onPressed: () async {
                        try {
                          final queued = await app.repairMissingDownloadAssets();
                          if (context.mounted) {
                            showAppSnack(
                              context,
                              queued == 0
                                  ? '没有需要补全的任务'
                                  : '正在补全 $queued 个任务的歌词与封面',
                            );
                          }
                        } catch (error) {
                          if (context.mounted) {
                            showAppSnack(context, '补全失败：$error');
                          }
                        }
                      },
                    ),
                  TextButton(
                    onPressed: () async {
                      final removed = await app.clearFinishedDownloads();
                      if (context.mounted && removed > 0) {
                        showAppSnack(context, '已清除 $removed 条下载记录');
                      }
                    },
                    child: const Text('清除记录', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
          if (tasks.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.download_for_offline_outlined,
                title: '暂无下载任务',
                subtitle: '歌曲、专辑和歌单都可以一键下载到本地',
                action: FilledButton(
                  onPressed: onOpenSearch,
                  child: const Text('去搜索音乐'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 130),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final tile = _DownloadTile(task: tasks[index]);
                  if (index == tasks.length - 1) return tile;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: tile,
                  );
                }, childCount: tasks.length),
              ),
            ),
        ],
      ),
    );
  }
}

/// Thin wrapper so this file keeps its private tile name while the row
/// itself lives in widgets/download_tile.dart (shared with the download
/// center page).
class _DownloadTile extends StatelessWidget {
  const _DownloadTile({required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context) => DownloadTile(task: task);
}

class _ListToolbar extends StatelessWidget {
  const _ListToolbar({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.iconColor,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color? iconColor;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    // The action row can carry up to six buttons; on a phone they would
    // squeeze the title into a vertical strip of single characters, so the
    // narrow layout stacks the actions under the title instead.
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final iconBox = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: (iconColor ?? AppColors.accent).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 20, color: iconColor ?? AppColors.accent),
    );
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            color: context.neutral(0.4),
          ),
        ),
      ],
    );
    if (narrow) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                iconBox,
                const SizedBox(width: 12),
                Expanded(child: titleBlock),
              ],
            ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 52),
                child: Wrap(
                  alignment: WrapAlignment.start,
                  spacing: 2,
                  children: actions,
                ),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      child: Row(
        children: [
          iconBox,
          const SizedBox(width: 12),
          Expanded(child: titleBlock),
          ...actions,
        ],
      ),
    );
  }
}

Future<String?> askCollectionName(BuildContext context) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('新建歌单'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: '给歌单起个名字'),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('创建'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}
