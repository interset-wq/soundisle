part of 'library_page.dart';

/// 曲库手机壳的 tab 条：钉在 PageHeaderBar 下方的独立 pinned sliver，高度固定。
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
          height: 42,
          padding: const EdgeInsets.only(left: 10, right: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.subtleBorder)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 10),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: 18,
                color: AppColors.accent,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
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
                    radius: 20,
                    onTap: onPlay,
                    child: SizedBox(
                      width: 40,
                      height: 40,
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

/// 歌手分组行：主流样式的圆形首字头像 + 歌手名 + 歌曲数，右侧展开与播放。
class _ArtistGroupHeader extends StatelessWidget {
  const _ArtistGroupHeader({
    required this.title,
    required this.count,
    required this.selectedCount,
    required this.expanded,
    required this.selecting,
    required this.onTap,
    required this.onPlay,
  });

  final String title;
  final int count;
  final int selectedCount;
  final bool expanded;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final trimmed = title.trim();
    final initial = trimmed.isEmpty
        ? '♪'
        : trimmed.characters.first.toUpperCase();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        child: Container(
          height: 58,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.subtleBorder)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 6),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: context.accentGradient,
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onAccent,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: selecting && selectedCount > 0
                            ? AppColors.accent
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$count 首歌曲',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.4),
                      ),
                    ),
                  ],
                ),
              ),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    selectedCount == 0
                        ? Icons.radio_button_unchecked_rounded
                        : (selectedCount == count
                              ? Icons.check_circle_rounded
                              : Icons.remove_circle_outline_rounded),
                    size: 18,
                    color: selectedCount == 0
                        ? context.neutral(0.28)
                        : AppColors.accent,
                  ),
                )
              else ...[
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: expanded ? '收起' : '展开',
                  onPressed: onTap,
                  icon: Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 17,
                    color: context.neutral(0.35),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '播放这组',
                  onPressed: onPlay,
                  icon: Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: AppColors.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 专辑分组行：方形封面缩略图 + 专辑名 + 歌手 · 歌曲数，右侧展开与播放。
class _AlbumGroupHeader extends StatelessWidget {
  const _AlbumGroupHeader({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.coverUrl,
    required this.selectedCount,
    required this.expanded,
    required this.selecting,
    required this.onTap,
    required this.onPlay,
  });

  final String title;
  final String subtitle;
  final int count;
  final String coverUrl;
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
          height: 64,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.neutral(0.04))),
          ),
          child: Row(
            children: [
              const SizedBox(width: 6),
              CoverArt(
                url: coverUrl,
                size: 48,
                radius: 8,
                seed: title,
                icon: Icons.album_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: selecting && selectedCount > 0
                            ? AppColors.accent
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle.isEmpty
                          ? '$count 首歌曲'
                          : '$subtitle · $count 首歌曲',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.4),
                      ),
                    ),
                  ],
                ),
              ),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    selectedCount == 0
                        ? Icons.radio_button_unchecked_rounded
                        : (selectedCount == count
                              ? Icons.check_circle_rounded
                              : Icons.remove_circle_outline_rounded),
                    size: 18,
                    color: selectedCount == 0
                        ? context.neutral(0.28)
                        : AppColors.accent,
                  ),
                )
              else ...[
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: expanded ? '收起' : '展开',
                  onPressed: onTap,
                  icon: Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 17,
                    color: context.neutral(0.35),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '播放这组',
                  onPressed: onPlay,
                  icon: Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: AppColors.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 文件夹分组行：文件夹图标 + 文件夹名 + 路径 · 歌曲数，右侧展开与播放。
class _FolderGroupHeader extends StatelessWidget {
  const _FolderGroupHeader({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.selectedCount,
    required this.expanded,
    required this.selecting,
    required this.onTap,
    required this.onPlay,
  });

  final String title;
  final String subtitle;
  final int count;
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
          height: 56,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.neutral(0.04))),
          ),
          child: Row(
            children: [
              const SizedBox(width: 6),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: context.neutral(0.06),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.folder_open_rounded,
                  size: 20,
                  color: context.neutral(0.55),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: selecting && selectedCount > 0
                            ? AppColors.accent
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle.isEmpty
                          ? '$count 首歌曲'
                          : '$subtitle · $count 首歌曲',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.4),
                      ),
                    ),
                  ],
                ),
              ),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    selectedCount == 0
                        ? Icons.radio_button_unchecked_rounded
                        : (selectedCount == count
                              ? Icons.check_circle_rounded
                              : Icons.remove_circle_outline_rounded),
                    size: 18,
                    color: selectedCount == 0
                        ? context.neutral(0.28)
                        : AppColors.accent,
                  ),
                )
              else ...[
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: expanded ? '收起' : '展开',
                  onPressed: onTap,
                  icon: Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 17,
                    color: context.neutral(0.35),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '播放这组',
                  onPressed: onPlay,
                  icon: Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: AppColors.accent,
                  ),
                ),
              ],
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
                fontSize: 11.5,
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
                mainAxisExtent: songRowExtent(context),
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
                  showSource: false,
                  selected: player.current?.key == song.key,
                  playing: player.playing && player.current?.key == song.key,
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
      borderRadius: BorderRadius.circular(AppRadius.lg),
      onTap: onTap,
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: context.subtleFill,
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(
                Icons.add_rounded,
                size: 30,
                color: context.neutral(0.38),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '新建歌单',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.neutral(0.55),
            ),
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
                    ? '完成后自动保存到系统 Music/Soundisle'
                    : app.settings.downloadDir,
                actions: [
                  if (missingAssets > 0)
                    IconButton(
                      tooltip: '补全全部歌词/封面',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 19),
                      onPressed: () async {
                        try {
                          final queued = await app
                              .repairMissingDownloadAssets();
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
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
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

/// Multi-select header shown above the local library while rows are picked.
class LibrarySelectionToolbar extends StatelessWidget {
  const LibrarySelectionToolbar({
    super.key,
    required this.count,
    required this.hasSongs,
    required this.allSelected,
    required this.onExit,
    required this.onToggleAll,
  });

  final int count;
  final bool hasSongs;
  final bool allSelected;
  final VoidCallback onExit;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: '退出多选',
            onPressed: onExit,
            icon: const Icon(Icons.close_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              count == 0 ? '请选择歌曲' : '已选 $count 首',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: hasSongs ? onToggleAll : null,
            child: Text(allSelected ? '取消全选' : '全选'),
          ),
        ],
      ),
    );
  }
}

/// Bottom action bar for the local library selection.
class LibraryBatchBar extends StatelessWidget {
  const LibraryBatchBar({
    super.key,
    required this.enabled,
    required this.showToolbox,
    required this.onPlay,
    required this.onQueue,
    required this.onCollection,
    required this.onToolbox,
    required this.onExport,
    required this.onDelete,
  });

  final bool enabled;
  final bool showToolbox;
  final VoidCallback onPlay;
  final VoidCallback onQueue;
  final VoidCallback onCollection;
  final VoidCallback onToolbox;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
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
                    onTap: enabled ? onPlay : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.queue_play_next_rounded,
                    label: '加入队列',
                    onTap: enabled ? onQueue : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.playlist_add_rounded,
                    label: '加入歌单',
                    onTap: enabled ? onCollection : null,
                  ),
                ),
                if (showToolbox)
                  Expanded(
                    child: _BatchAction(
                      icon: Icons.auto_fix_high_rounded,
                      label: '工具箱',
                      onTap: enabled ? onToolbox : null,
                    ),
                  ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.devices_other_rounded,
                    label: '导出',
                    onTap: enabled ? onExport : null,
                  ),
                ),
                Expanded(
                  child: _BatchAction(
                    icon: Icons.delete_outline_rounded,
                    label: '删除',
                    color: Colors.redAccent,
                    onTap: enabled ? onDelete : null,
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
