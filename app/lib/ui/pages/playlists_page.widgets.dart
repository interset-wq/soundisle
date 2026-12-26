part of 'playlists_page.dart';

// -------------------------------------------------------------------- widgets

/// Section heading: 17px title with one line of context.
class _Head extends StatelessWidget {
  const _Head({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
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
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      child: Text(label, style: TextStyle(color: context.neutral(0.45))),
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
              Icon(
                Icons.cloud_off_rounded,
                size: 16,
                color: context.neutral(0.45),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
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
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: context.neutral(0.42),
              ),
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
              HoverLift(
                child: PlaylistCard(
                  playlist: playlist,
                  width: cardWidth,
                  onTap: () => onOpen(playlist),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 歌单网格的同构骨架：方封面块 + 两行文字块，形状与 [PlaylistCard] 一致，
/// 带 900ms 呼吸脉冲（与榜单骨架一致）。
class _PlaylistGridSkeleton extends StatefulWidget {
  const _PlaylistGridSkeleton({this.rows = 2});

  final int rows;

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
            // 与真实 _PlaylistGrid 的 minCardWidth（phone ? 130 : 168）一致，
            // 否则 PC 上骨架的列数和卡片宽度与加载后的内容对不上。phone 的
            // 判定必须与真实页面同源（MediaQuery 窗口宽度）。
            final phone = MediaQuery.sizeOf(context).width < 560;
            var columns = (width / (phone ? 130 : 168)).floor();
            if (columns < 2) columns = 2;
            if (columns > 7) columns = 7;
            final cardWidth = (width - spacing * (columns - 1)) / columns;
            Widget card() => SizedBox(
              width: cardWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  block(cardWidth, cardWidth, radius: 20),
                  const SizedBox(height: 8),
                  block(cardWidth * 0.92, 13, radius: 4, color: lineFill),
                  const SizedBox(height: 4),
                  block(cardWidth * 0.62, 13, radius: 4, color: lineFill),
                  const SizedBox(height: 5),
                  block(cardWidth * 0.45, 11, radius: 4, color: lineFill),
                ],
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
