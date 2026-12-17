part of 'playlists_page.dart';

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
    return SegmentedButton<_Browse>(
      segments: const [
        ButtonSegment(
          value: _Browse.recommend,
          label: Text('推荐', style: TextStyle(fontSize: 12.5)),
          icon: Icon(Icons.auto_awesome_rounded, size: 14),
        ),
        ButtonSegment(
          value: _Browse.category,
          label: Text('分类', style: TextStyle(fontSize: 12.5)),
          icon: Icon(Icons.category_rounded, size: 14),
        ),
      ],
      selected: {mode},
      onSelectionChanged: (selection) => onSelect(selection.first),
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        ),
      ),
      showSelectedIcon: false,
    );
  }
}

/// "更多 N 个" / "收起" — sized like a pill so it sits inside a [PillWrap].
/// Built on the built-in [TextButton] so its states come from Material.
class _ChipTextAction extends StatelessWidget {
  const _ChipTextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(label, style: TextStyle(color: context.neutral(0.45))),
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
    // A phone banner is 172px; a 21px two-line title plus the meta row would
    // press against the bottom edge, so the type steps down with the height.
    final compact = height < 190;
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
                  left: 16,
                  right: 16,
                  bottom: compact ? 12 : 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 11 : 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 17.5 : 21,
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

/// 歌单网格的同构骨架：方封面块 + 两行文字块，形状与 [PlaylistCard] 一致，
/// 带 900ms 呼吸脉冲（与榜单骨架一致），可选一个顶部大卡占位。
class _PlaylistGridSkeleton extends StatefulWidget {
  const _PlaylistGridSkeleton({this.rows = 2, this.heroHeight});

  final int rows;

  /// 非空时在网格上方先画一个整宽大卡（对应「编辑推荐」的 hero）。
  final double? heroHeight;

  @override
  State<_PlaylistGridSkeleton> createState() => _PlaylistGridSkeletonState();
}

class _PlaylistGridSkeletonState extends State<_PlaylistGridSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    // Match the charts skeleton's contrast. The old 5% fill was nearly the
    // page background, so on a phone the loading state read as a blank page;
    // only the image shimmers that appear after content loads were visible.
    final fillLow = ink.withValues(alpha: dark ? 0.08 : 0.07);
    final fillHigh = ink.withValues(alpha: dark ? 0.16 : 0.15);
    final lineLow = ink.withValues(alpha: dark ? 0.05 : 0.05);
    final lineHigh = ink.withValues(alpha: dark ? 0.11 : 0.11);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_controller.value);
        final cardFill = Color.lerp(fillLow, fillHigh, t)!;
        final lineFill = Color.lerp(lineLow, lineHigh, t)!;
        Widget block(double w, double h, {double radius = 6, Color? color}) =>
            Container(
              width: w,
              height: h,
              decoration: BoxDecoration(
                color: color ?? cardFill,
                borderRadius: BorderRadius.circular(radius),
              ),
            );
        return LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 14.0;
            final width = constraints.maxWidth;
            var columns = (width / 130).floor();
            if (columns < 2) columns = 2;
            if (columns > 7) columns = 7;
            final cardWidth = (width - spacing * (columns - 1)) / columns;
            Widget card() => SizedBox(
              width: cardWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  block(cardWidth, cardWidth, radius: 10),
                  const SizedBox(height: 8),
                  block(cardWidth * 0.8, 12, color: lineFill),
                  const SizedBox(height: 6),
                  block(cardWidth * 0.55, 10, color: lineFill),
                ],
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.heroHeight != null)
                  block(width, widget.heroHeight!, radius: 14),
                Wrap(
                  spacing: spacing,
                  runSpacing: 18,
                  children: [
                    for (var i = 0; i < widget.rows * columns; i++) card(),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}
