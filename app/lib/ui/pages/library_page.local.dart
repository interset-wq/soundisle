part of 'library_page.dart';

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

  /// 本地曲库工具行的搜索框默认收成图标，点击展开输入，避免窄内容列溢出。
  bool _searchOpen = false;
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

  Future<void> _importAudioFiles(AppState app) async {
    try {
      final summary = await app.importLocalAudioFiles();
      if (!mounted || summary == null) return;
      showAppSnack(context, summary.message);
    } catch (error) {
      if (mounted) showAppSnack(context, '导入失败：$error');
    }
  }

  Future<void> _openToolboxForLibrary(List<Song> picked) async {
    final paths = localToolboxPaths(picked);
    if (paths.isEmpty) return showAppSnack(context, '选中的歌曲没有本地文件');
    await showLocalToolboxSheet(context, paths, onChoose: _exitSelection);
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
    final selectionBar = LibrarySelectionToolbar(
      count: picked.length,
      hasSongs: songs.isNotEmpty,
      allSelected: allSelected,
      onExit: _exitSelection,
      onToggleAll: () => setState(() {
        if (allSelected) {
          _selected.clear();
        } else {
          _selected.addAll(songs.map((song) => song.key));
        }
      }),
    );
    final batchBar = LibraryBatchBar(
      enabled: picked.isNotEmpty,
      showToolbox: true,
      onPlay: () {
        final queue = List<Song>.of(picked);
        _exitSelection();
        playSongList(context, queue, 0);
      },
      onQueue: () {
        for (final song in picked) {
          player.addToQueue(song);
        }
        _exitSelection();
        showAppSnack(context, '已加入 ${picked.length} 首到播放队列');
      },
      onCollection: () => showAddToCollectionSongs(context, picked),
      onToolbox: () => _openToolboxForLibrary(picked),
      onExport: () {
        final songs = List<Song>.of(picked);
        showExportSheet(
          context,
          selectors: {
            'songs': [for (final song in songs) song.toJson()],
          },
          subtitle: '来源：已选 ${songs.length} 首本地歌曲',
          initialName: '我的导出',
        );
      },
      onDelete: () => _deleteSelected(app, player, picked),
    );
    // The phone shell pins only the large title and the tab strip.
    final middle = wide
        ? <Widget>[
            if (_selecting)
              selectionBar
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
            if (_selecting) batchBar,
          ]
        : <Widget>[
            if (_selecting) selectionBar,
            // Keep the search field above the nested scroll view: placing it
            // in an inner sliver let autofocus scroll it behind the pinned
            // header/tab strip (and clip it when the keyboard opened).
            if (!_selecting && _searching) _searchField(),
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
                  ..._contentSlivers(allSongs, songs, player),
                ],
              ),
            ),
            if (_selecting) batchBar,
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
        SliverFillRemaining(
          hasScrollBody: false,
          child: _emptySearch(allSongs.length),
        ),
      ];
    }
    if (_groupMode == LocalGroupMode.none) {
      final columns = songListColumns(context);
      return [
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 130),
          // One column (phones) keeps the tile's intrinsic height so large
          // text cannot overflow a fixed row; the multi-column desktop grid
          // still needs an explicit extent.
          sliver: columns == 1
              ? SliverList.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, index) => _songTile(
                    song: songs[index],
                    queue: songs,
                    index: index,
                    player: player,
                  ),
                )
              : SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: songRowExtent(context),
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
    final groups = groupLocalSongs(songs, _groupMode);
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
      subtitle: LocalAudioImport.supported
          ? StorageBridge.supported
                ? '从设备选择音频导入，从歌曲菜单下载，或把之前保存在 Music/Soundisle 的歌曲导回来'
                : '从设备选择音频导入，或从歌曲菜单下载后自动出现在这里'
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
          if (LocalAudioImport.supported)
            OutlinedButton.icon(
              onPressed: app.importingLocalAudio
                  ? null
                  : () => _importAudioFiles(app),
              icon: app.importingLocalAudio
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(app.importingLocalAudio ? '导入中…' : '从设备导入音乐'),
            ),
          if (StorageBridge.supported)
            OutlinedButton(
              onPressed: app.importingExported
                  ? null
                  : () => _importFromMusic(app),
              child: Text(
                app.importingExported ? '导入中…' : '从 Music/Soundisle 导入',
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
              onPressed: () =>
                  openInFileManager(context, app.settings.downloadDir),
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
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 工具行整体固定约 800px：队列面板等把内容列压窄（~570px）时
          // 单行放不下，分两行——分组 pills 独占一行，操作组一行。
          final actions = <Widget>[
            _searchOpen
                ? Expanded(
                    child: SizedBox(
                      height: 30,
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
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
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 32,
                          ),
                          suffixIcon: InkWell(
                            onTap: () {
                              _searchController.clear();
                              setState(() {
                                _query = '';
                                _searchOpen = false;
                              });
                            },
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: context.neutral(0.4),
                              ),
                            ),
                          ),
                          suffixIconConstraints: const BoxConstraints(
                            minWidth: 36,
                          ),
                          filled: true,
                          fillColor: context.neutral(0.05),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: context.neutral(0.07),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: context.neutral(0.07),
                            ),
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
                  )
                : IconButton(
                    tooltip: '在音乐库中搜索',
                    onPressed: () => setState(() => _searchOpen = true),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.search_rounded, size: 20),
                    color: context.neutral(0.55),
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
              child: Chip(
                label: Row(
                  mainAxisSize: MainAxisSize.min,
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
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                side: BorderSide(color: context.neutral(0.1)),
                backgroundColor: Colors.transparent,
              ),
            ),
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              tooltip: '更多',
              position: PopupMenuPosition.under,
              onSelected: (value) {
                switch (value) {
                  case 'import-audio':
                    unawaited(_importAudioFiles(app));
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
                if (LocalAudioImport.supported)
                  PopupMenuItem(
                    value: 'import-audio',
                    height: 38,
                    enabled: !app.importingLocalAudio,
                    child: const _MenuRow(
                      icon: Icons.upload_file_rounded,
                      label: '从设备导入音乐',
                    ),
                  ),
                if (visible.isNotEmpty)
                  const PopupMenuItem(
                    value: 'play',
                    height: 38,
                    child: _MenuRow(
                      icon: Icons.play_arrow_rounded,
                      label: '播放全部',
                    ),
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
                      label: '从 Music/Soundisle 导入',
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
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                  Icons.more_horiz_rounded,
                  size: 20,
                  color: context.neutral(0.55),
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
          ];
          if (constraints.maxWidth >= 520) {
            return Row(
              children: [
                Expanded(child: _groupPills()),
                const SizedBox(width: 10),
                ...actions,
              ],
            );
          }
          return Column(
            children: [
              SizedBox(width: double.infinity, child: _groupPills()),
              const SizedBox(height: 10),
              Row(children: actions),
            ],
          );
        },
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
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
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
          // The field now sits above the scrollable toolbar, so it needs its
          // own way out: clear the query, then close on the second tap.
          suffixIcon: IconButton(
            tooltip: _query.isEmpty ? '关闭搜索' : '清除',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.close_rounded,
              size: 17,
              color: context.neutral(0.45),
            ),
            onPressed: () {
              if (_query.isNotEmpty) {
                _searchController.clear();
                setState(() => _query = '');
              } else {
                _clearSearch();
              }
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
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: SongTableHeader(selecting: _selecting, showSize: true),
        ),
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 130),
          sliver: SliverFixedExtentList(
            itemExtent: kSongRowExtent + 8,
            delegate: SliverChildBuilderDelegate((context, index) {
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
                playing:
                    !_selecting && player.playing && playingKey == song.key,
                onTap: _selecting
                    ? () => _toggle(song)
                    : () => playSongList(context, songs, index),
                onLongPress: _selecting ? null : () => _enterSelection(song),
                onMore: () => showSongActions(context, song),
                showSize: true,
              );
            }, childCount: songs.length),
          ),
        ),
      ],
    );
  }

  /// Artists, albums and folders share one table with collapsible headers, so
  /// a grouped view looks exactly like the flat song list instead of switching
  /// to a different row widget.
  Widget _groupedList(List<Song> songs, PlayerController player) {
    final groups = groupLocalSongs(songs, _groupMode);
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
          final expanded = _selecting || _expandedGroups.contains(row.key);
          final selectedCount = row.songs
              .where((song) => _selected.contains(song.key))
              .length;
          final onTap = _selecting
              ? () => _toggleGroup(row)
              : () => _toggleExpanded(row);
          final onPlay = _selecting
              ? null
              : () => playSongList(context, row.songs, 0);
          // 歌手分组用主流的圆形首字头像行；专辑分组用封面缩略图行；
          // 文件夹沿用表格行。
          if (_groupMode == LocalGroupMode.artist) {
            return _ArtistGroupHeader(
              title: row.title,
              count: row.songs.length,
              selectedCount: selectedCount,
              expanded: expanded,
              selecting: _selecting,
              onTap: onTap,
              onPlay: onPlay,
            );
          }
          if (_groupMode == LocalGroupMode.album) {
            final withCover = row.songs.firstWhere(
              (song) => song.cover.isNotEmpty,
              orElse: () => row.songs.first,
            );
            return _AlbumGroupHeader(
              title: row.title,
              subtitle: row.subtitle,
              count: row.songs.length,
              coverUrl: app.api.coverUrl(
                withCover.cover,
                source: withCover.source,
              ),
              selectedCount: selectedCount,
              expanded: expanded,
              selecting: _selecting,
              onTap: onTap,
              onPlay: onPlay,
            );
          }
          if (_groupMode == LocalGroupMode.folder) {
            return _FolderGroupHeader(
              title: row.title,
              subtitle: row.subtitle,
              count: row.songs.length,
              selectedCount: selectedCount,
              expanded: expanded,
              selecting: _selecting,
              onTap: onTap,
              onPlay: onPlay,
            );
          }
          return _GroupHeader(
            title: row.title,
            subtitle: row.subtitle.isEmpty
                ? '${row.songs.length} 首'
                : '${row.subtitle} · ${row.songs.length} 首',
            total: row.songs.length,
            selectedCount: selectedCount,
            expanded: expanded,
            selecting: _selecting,
            onTap: onTap,
            onPlay: onPlay,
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
                case 'import-audio':
                  unawaited(_importAudioFiles(app));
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
              if (LocalAudioImport.supported)
                PopupMenuItem(
                  value: 'import-audio',
                  height: 38,
                  enabled: !app.importingLocalAudio,
                  child: const _MenuRow(
                    icon: Icons.upload_file_rounded,
                    label: '从设备导入音乐',
                  ),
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
                    label: '从 Music/Soundisle 导入',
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
                  child: _MenuRow(icon: Icons.checklist_rounded, label: '批量管理'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
