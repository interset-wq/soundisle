part of 'home_page.dart';

/// 榜单页骨架屏：与实际布局同构（英雄区 + 横滑卡带 + 热歌行），
/// 数据到达前的占位形状和真实 UI 一致。
class _ToplistSkeleton extends StatefulWidget {
  const _ToplistSkeleton();

  @override
  State<_ToplistSkeleton> createState() => _ToplistSkeletonState();
}

class _ToplistSkeletonState extends State<_ToplistSkeleton>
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
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.55,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 断点必须与真实页面同源：home_page 用 MediaQuery 窗口宽度判定
          // twoPane/phone，而不是这里的内容宽度（窗口宽 − 页边距）。用
          // constraints 会在断点附近（如窗口 1040~1100）与真实布局错开。
          final windowWidth = MediaQuery.sizeOf(context).width;
          // >=560 同 _HotSection 的 twoColumn 阈值：热歌行成对双列。
          final twoColumn = windowWidth >= 560;
          // 同真实主推块的回退逻辑同步（home_page.dart _featuredBlock 外层）：
          // 真实块先按窗口宽过 twoPane 门槛，再用其 LayoutBuilder 的内容列宽
          // 判定"内容列 - 346 >= 420"，内容列被队列面板压窄时会回退 Hero。
          // 骨架没有真实块外层的 SliverPadding（左右各 24），换算后为
          // constraints - 48 >= 766。
          final twoPane =
              windowWidth >= 1040 && constraints.maxWidth - 48 >= 766;
          Widget hotRow(int i) => Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: context.neutral(0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 占位条宽度用占比而不是固定值：双列窄栏的 Expanded 只有
                    // 一百多像素，固定 150~210px 会横向溢出。
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.62,
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                          color: context.neutral(0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.4,
                      child: Container(
                        height: 10,
                        decoration: BoxDecoration(
                          color: context.neutral(0.10),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          Widget hotSection() {
            final rows = <Widget>[];
            if (!twoColumn) {
              for (var i = 0; i < 6; i++) {
                rows.add(hotRow(i));
                rows.add(const SizedBox(height: 14));
              }
            } else {
              for (var i = 0; i < 6; i += 2) {
                rows.add(
                  Row(
                    children: [
                      Expanded(child: hotRow(i)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: i + 1 < 6 ? hotRow(i + 1) : const SizedBox(),
                      ),
                    ],
                  ),
                );
                rows.add(const SizedBox(height: 14));
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows,
            );
          }

          if (twoPane) {
            // 桌面双栏：左主推榜单（标题条 + 聚光卡 + 排名行 + 按钮行），
            // 右固定 320px 的“更多榜单”2×2 封面卡；无横滑卡带。
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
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
                            Container(
                              width: 180,
                              height: 14,
                              decoration: BoxDecoration(
                                color: context.neutral(0.16),
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Container(
                              height: 84,
                              decoration: BoxDecoration(
                                color: context.neutral(0.14),
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (var i = 0; i < 4; i++) ...[
                              hotRow(i),
                              const SizedBox(height: 10),
                            ],
                            Row(
                              children: [
                                // 按钮占位用弹性宽度：110/120 固定值在双列
                                // 窄栏（~234px）会超出 3~27px。
                                Expanded(
                                  flex: 1,
                                  child: Container(
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: context.neutral(0.16),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: Container(
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: context.neutral(0.10),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 26),
                      SizedBox(
                        width: 320,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 96,
                              height: 14,
                              decoration: BoxDecoration(
                                color: context.neutral(0.16),
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (var r = 0; r < 2; r++) ...[
                              Row(
                                children: [
                                  for (var c = 0; c < 2; c++) ...[
                                    if (c > 0) const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          AspectRatio(
                                            aspectRatio: 1,
                                            child: Container(
                                              decoration: BoxDecoration(
                                                color: context.neutral(0.12),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Container(
                                            width: 100,
                                            height: 10,
                                            decoration: BoxDecoration(
                                              color: context.neutral(0.14),
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Container(
                                            width: 64,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              color: context.neutral(0.10),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (r == 0) const SizedBox(height: 14),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  hotSection(),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 英雄区
                Container(
                  height: 210,
                  decoration: BoxDecoration(
                    color: context.neutral(0.14),
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                const SizedBox(height: 24),
                // “更多榜单”标题条
                Container(
                  width: 96,
                  height: 14,
                  decoration: BoxDecoration(
                    color: context.neutral(0.16),
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                const SizedBox(height: 12),
                // 横滑卡带
                SizedBox(
                  height: 130,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: 4,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (_, _) => Container(
                      width: 96,
                      decoration: BoxDecoration(
                        color: context.neutral(0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                // 热歌行 × 6（宽屏双列）
                hotSection(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HotSection extends StatelessWidget {
  const _HotSection({
    required this.songs,
    required this.twoColumn,
    required this.player,
    required this.onPlayAll,
  });

  final List<Song> songs;
  final bool twoColumn;
  final PlayerController player;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    Widget row(int index) {
      return _HotSongRow(
        song: songs[index],
        rank: index + 1,
        queue: songs,
        index: index,
        player: player,
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _Head(title: '热门歌曲', action: '播放全部', onAction: onPlayAll),
          ),
          if (!twoColumn)
            ...List.generate(songs.length, row)
          else
            for (var i = 0; i < songs.length; i += 2)
              Row(
                children: [
                  Expanded(child: row(i)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: i + 1 < songs.length ? row(i + 1) : const SizedBox(),
                  ),
                ],
              ),
        ],
      ),
    );
  }
}

/// 热门歌曲行：序号 + 封面 + 标题/歌手·专辑 两行 + 时长 + 更多。
/// 刻意不使用 accent：榜单区保持中性灰阶（网易云式），青蓝色只留给
/// 播放器状态等真正的操作反馈。
class _HotSongRow extends StatelessWidget {
  const _HotSongRow({
    required this.song,
    required this.rank,
    required this.queue,
    required this.index,
    required this.player,
  });

  final Song song;
  final int rank;
  final List<Song> queue;
  final int index;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final active = player.current?.key == song.key;
    final playing = player.playing && active;
    final albumLine = [
      song.displayArtist,
      if (song.album.isNotEmpty) song.album,
    ].join(' · ');
    return Material(
      color: active
          ? AppColors.accent.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.md),
        hoverColor: context.neutral(0.05),
        onTap: () => playSongList(context, queue, index),
        onSecondaryTap: () => showSongActions(context, song),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: rank <= 3 ? FontWeight.w800 : FontWeight.w600,
                    color: rank <= 3 ? AppColors.accent : context.neutral(0.45),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 46,
                radius: 12,
                seed: song.name,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (playing) ...[
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 13,
                            color: context.neutral(0.92),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: active ? context.neutral(0.92) : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      albumLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (song.duration > 0)
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.neutral(0.45),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '更多',
                onPressed: () => showSongActions(context, song),
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: context.neutral(0.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
