import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/platform_actions.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';

/// iOS-style large-title page header, matching myMusic's 32sp bold title.
///
/// The destination title opens large at the top start and collapses into a
/// pinned left-aligned title bar while scrolling. The expanded style is a
/// local headlineMedium override so the collapse interpolation between the
/// SDK's headlineMedium (expanded) and titleLarge (collapsed) is preserved.
class LargeTitleBar extends StatelessWidget implements PreferredSizeWidget {
  const LargeTitleBar({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.bottom,
  });

  final String title;

  /// Small line under the expanded title (e.g. the active platform on the
  /// 榜单 page). Only shown while the bar is expanded.
  final String? subtitle;

  final List<Widget> actions;

  /// Optional widget pinned under the title bar (e.g. a tab strip).
  final PreferredSizeWidget? bottom;

  @override
  Size get preferredSize => Size.fromHeight(
    152 + (bottom?.preferredSize.height ?? 0),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          headlineMedium: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: theme.colorScheme.onSurface,
          ),
        ),
      ),
      child: Builder(
        builder: (context) {
          // 展开态在标题下挂一行副标题；折叠后 SliverAppBar.large 只保留
          // 主标题，所以这里用滚动位置感知的组件在收起时把它藏掉。
          final expandedTitle = Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ],
          );
          return SliverAppBar.large(
            centerTitle: false,
            backgroundColor: theme.scaffoldBackgroundColor,
            // No tint at rest; a subtle surface tint once content scrolls
            // underneath keeps the header readable without a hard divider.
            scrolledUnderElevation: 2,
            title: subtitle == null ? Text(title) : expandedTitle,
            actions: actions,
            bottom: bottom,
          );
        },
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.subtitle, this.action, this.onAction});

  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: TextStyle(fontSize: 12, color: context.neutral(0.45))),
                ],
              ],
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              child: Text(action!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.name, this.dense = false});

  final String name;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(name);
    // Saturated source colours are designed for dark surfaces; on the light
    // theme amber/teal text on a pale tint is nearly invisible, so darken the
    // ink while keeping the tint.
    final light = Theme.of(context).brightness == Brightness.light;
    final ink = light ? Color.lerp(color, Colors.black, 0.38)! : color;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 5 : 7, vertical: dense ? 1 : 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: light ? 0.12 : 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ink.withValues(alpha: 0.4), width: 0.7),
      ),
      child: Text(
        name,
        style: TextStyle(fontSize: dense ? 9 : 10, fontWeight: FontWeight.w700, color: ink, height: 1.2),
      ),
    );
  }

  Color _colorFor(String source) {
    switch (source) {
      case 'netease':
        return const Color(0xFFFF5A6E);
      case 'qq':
        return const Color(0xFF31C27C);
      case 'kugou':
        return const Color(0xFF2E8BFF);
      case 'kuwo':
        return const Color(0xFFFFB02E);
      case 'migu':
        return const Color(0xFFFF4D8D);
      case 'soda':
        return const Color(0xFF25D0C0);
      case 'bilibili':
        return const Color(0xFFFF7AAE);
      case 'apple':
        return const Color(0xFFFA5C7A);
      case 'spotify':
        return const Color(0xFF1ED760);
      default:
        return AppColors.accent;
    }
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.subtleBorder),
      ),
      child: child,
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.neutral(0.05),
              ),
              child: Icon(icon, size: 34, color: context.neutral(0.35)),
            ),
            const SizedBox(height: 18),
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: context.neutral(0.42), height: 1.5),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class LoadingList extends StatefulWidget {
  const LoadingList({super.key, this.count = 8, this.columns});

  final int count;

  /// Skeleton column count. Defaults to [songListColumns] so the skeleton
  /// mirrors the real layout; pass 1 to force the phone-style list (e.g. the
  /// desktop collection page keeps a single full-width column).
  final int? columns;

  @override
  State<LoadingList> createState() => _LoadingListState();
}

class _LoadingListState extends State<LoadingList> with SingleTickerProviderStateMixin {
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
    // A gentle pulse reads as "loading" without the jank of a full shimmer.
    return FadeTransition(
      opacity: Tween<double>(begin: 0.55, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: (widget.columns ?? songListColumns(context)) > 1
          ? _buildGrid(context)
          : _buildList(),
    );
  }

  Widget _buildList() {
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: widget.count,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, index) => _SkeletonRow(index: index),
    );
  }

  Widget _buildGrid(BuildContext context) {
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisExtent: 54,
        crossAxisSpacing: 8,
        mainAxisSpacing: 12,
      ),
      itemCount: widget.count,
      itemBuilder: (_, index) => _SkeletonRow(index: index),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: context.neutral(0.14),
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 150 + (index % 3) * 30,
                height: 12,
                decoration: BoxDecoration(
                  color: context.neutral(0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const SizedBox(height: 9),
              Container(
                width: 90,
                height: 10,
                decoration: BoxDecoration(
                  color: context.neutral(0.10),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shows a short status message.
///
/// [aboveBar] is the height of a fixed bottom player bar: when set, the snack
/// floats just above that bar instead of covering the controls that triggered
/// it. [duration] lets high-frequency toggles disappear faster.
void showAppSnack(
  BuildContext context,
  String message, {
  double aboveBar = 0,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!context.mounted) return;
  // The mini player and the desktop transport bar are persistent chrome: a
  // fixed snackbar sits on top of them and hides the very controls the message
  // is about ("已加入下载队列" over the play button). Reserve their height
  // unless the caller asked for something else.
  final clearance = aboveBar > 0 ? aboveBar : _chromeClearance(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: duration,
      behavior: clearance > 0
          ? SnackBarBehavior.floating
          : SnackBarBehavior.fixed,
      margin: clearance > 0
          ? EdgeInsets.fromLTRB(16, 0, 16, clearance + 8)
          : null,
    ),
  );
}

/// Height of the playback chrome at the bottom of the window, if any.
double _chromeClearance(BuildContext context) {
  PlayerController player;
  try {
    player = Provider.of<PlayerController>(context, listen: false);
  } catch (_) {
    return 0;
  }
  if (!player.hasSong) return 0;
  // Wide windows keep the 82px transport bar; phones and narrow windows stack a
  // 62px capsule mini player above the tab bar.
  return usesDesktopShell(context) ? 88 : 84;
}

/// Reveals [path] in the system file manager and reports the result.
Future<void> openInFileManager(BuildContext context, String path) async {
  final target = path.trim();
  if (target.isEmpty) {
    showAppSnack(context, '还没有设置本地音乐目录');
    return;
  }
  final opened = await openDirectory(target);
  if (!context.mounted) return;
  showAppSnack(
    context,
    opened ? '已在文件管理器中打开' : '无法打开目录，请手动前往：$target',
  );
}

/// Round translucent back button used on top of blurred cover headers.
///
/// Shared by playlist, ranking and collection detail pages so the back affordance
/// is identical everywhere.
class CoverBackButton extends StatelessWidget {
  const CoverBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: onPressed ?? () => Navigator.maybePop(context),
      icon: Container(
        padding: const EdgeInsets.all(6),
        // The scrim sits on top of the blurred cover in both themes, so the
        // icon stays white instead of following onSurface.
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.38),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.arrow_back_ios_new_rounded,
          size: 16,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Hand cursor over a clickable surface.
///
/// Flutter's [InkWell] does not change the cursor by default, so mouse users
/// get no cue that a row or card can be clicked. Wrapping the tappable area in
/// this widget keeps the behaviour consistent without changing visuals.
class ClickCursor extends StatelessWidget {
  const ClickCursor({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(cursor: SystemMouseCursors.click, child: child);
  }
}

/// Gently lifts tappable cards when a mouse hovers over them.
///
/// Pointer-only: touch devices never fire hover events, so phone layouts keep
/// their existing behaviour.
class HoverLift extends StatefulWidget {
  const HoverLift({
    super.key,
    required this.child,
    this.scale = 1.02,
    this.duration = const Duration(milliseconds: 150),
  });

  final Widget child;
  final double scale;
  final Duration duration;

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        scale: _hovered ? widget.scale : 1,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

