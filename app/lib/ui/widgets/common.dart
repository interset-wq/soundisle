import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/platform_actions.dart';
import '../../core/player_controller.dart';
import '../../core/app_state.dart';
import '../responsive.dart';
import '../theme.dart';
import 'app_sidebar.dart'
    show
        kSidebarExpandedWidth,
        kSidebarCollapsedWidth,
        kSidebarAutoCollapseWidth;

/// Standard Material page header for phone-shell tabs.
///
/// A pinned [SliverAppBar] with the destination title at normal toolbar size
/// instead of expanding into a tall iOS-style large title.
class PageHeaderBar extends StatelessWidget implements PreferredSizeWidget {
  const PageHeaderBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.bottom,
  });

  final String title;

  /// Optional action before the title (for example a back button).
  final Widget? leading;

  final List<Widget> actions;

  /// Optional widget pinned under the title bar (e.g. a tab strip).
  final PreferredSizeWidget? bottom;

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.scaffoldBackgroundColor;
    final dark = theme.brightness == Brightness.dark;
    final bg = Color.alphaBlend(
      (dark ? Colors.white : Colors.black).withValues(
        alpha: dark ? 0.06 : 0.03,
      ),
      base,
    );
    return SliverAppBar(
      pinned: true,
      centerTitle: false,
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      systemOverlayStyle: theme.appBarTheme.systemOverlayStyle,
      leading: leading,
      titleSpacing: leading == null ? 20 : 0,
      title: Text(
        title,
        style: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: theme.colorScheme.onSurface,
        ),
      ),
      actions: [...actions, const SizedBox(width: 8)],
      bottom: bottom,
      shape: Border(bottom: BorderSide(color: context.subtleBorder)),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.neutral(0.45),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              child: Text(
                action!,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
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
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 6 : 8,
        vertical: dense ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: light ? 0.12 : 0.16),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: ink.withValues(alpha: 0.28), width: 0.8),
      ),
      child: Text(
        name,
        style: TextStyle(
          fontSize: dense ? 9.5 : 10.5,
          fontWeight: FontWeight.w700,
          color: ink,
          height: 1.2,
        ),
      ),
    );
  }

  Color _colorFor(String source) {
    switch (source.toLowerCase()) {
      case 'netease':
      case '网易云音乐':
        return const Color(0xFFFF5A6E);
      case 'qq':
      case 'qq 音乐':
      case 'qq音乐':
        return const Color(0xFF31C27C);
      case 'kugou':
      case '酷狗音乐':
        return const Color(0xFF2E8BFF);
      case 'kuwo':
      case '酷我音乐':
        return const Color(0xFFFFB02E);
      case 'migu':
      case '咪咕音乐':
        return const Color(0xFFFF4D8D);
      case 'qianqian':
      case '千千音乐':
        return const Color(0xFF7C6CFF);
      case 'soda':
      case '汽水音乐':
        return const Color(0xFF25D0C0);
      case 'bilibili':
      case '哔哩哔哩':
        return const Color(0xFFFF7AAE);
      case 'apple':
      case 'apple music':
        return const Color(0xFFFA5C7A);
      case 'spotify':
        return const Color(0xFF1ED760);
      case 'joox':
        return const Color(0xFF36C5F0);
      case 'jamendo':
        return const Color(0xFFFF8A3D);
      case 'fivesing':
      case '5sing':
        return const Color(0xFF49C6A8);
      default:
        return AppColors.accent;
    }
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: child,
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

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
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.accent.withValues(alpha: 0.18),
                    AppColors.accentAlt.withValues(alpha: 0.10),
                  ],
                ),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(icon, size: 34, color: AppColors.accent),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 7),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: context.neutral(0.42),
                  height: 1.5,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

class LoadingList extends StatefulWidget {
  const LoadingList({super.key, this.count = 8, this.columns, this.padding});

  final int count;

  /// Skeleton column count. Defaults to [songListColumns] so the skeleton
  /// mirrors the real layout; pass 1 to force the phone-style list (e.g. the
  /// desktop collection page keeps a single full-width column).
  final int? columns;

  /// Inner padding around the skeleton rows. Defaults to the dense song-grid
  /// gutter; pass a tighter value when the skeleton already sits in a card.
  final EdgeInsetsGeometry? padding;

  @override
  State<LoadingList> createState() => _LoadingListState();
}

class _LoadingListState extends State<LoadingList>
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
    // A gentle pulse reads as "loading" without the jank of a full shimmer.
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.55,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: (widget.columns ?? songListColumns(context)) > 1
          ? _buildGrid(context)
          : _buildList(context),
    );
  }

  EdgeInsetsGeometry get _padding =>
      widget.padding ?? const EdgeInsets.symmetric(horizontal: 20, vertical: 4);

  Widget _buildList(BuildContext context) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: _padding,
      itemCount: widget.count,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (_, index) => _SkeletonRow(index: index),
    );
  }

  Widget _buildGrid(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: _padding,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisExtent: kSongRowExtent,
        crossAxisSpacing: 8,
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    final fill = ink.withValues(alpha: dark ? 0.12 : 0.1);
    final line = ink.withValues(alpha: dark ? 0.14 : 0.11);
    final meta = ink.withValues(alpha: dark ? 0.09 : 0.07);
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(13),
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FractionallySizedBox(
                widthFactor: index.isEven ? 0.58 : 0.7,
                child: Container(
                  height: 12,
                  decoration: BoxDecoration(
                    color: line,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              FractionallySizedBox(
                widthFactor: index.isEven ? 0.36 : 0.44,
                child: Container(
                  height: 10,
                  decoration: BoxDecoration(
                    color: meta,
                    borderRadius: BorderRadius.circular(5),
                  ),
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
  // is about. Reserve their height unless the caller asked for something else.
  final clearance = aboveBar > 0 ? aboveBar : _chromeClearance(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();

  double left = 16;
  double right = 16;
  if (clearance > 0 && usesDesktopShell(context)) {
    try {
      final app = Provider.of<AppState>(context, listen: false);
      final width = MediaQuery.sizeOf(context).width;
      final canExpandSidebar = width >= kSidebarAutoCollapseWidth;
      final sidebarCollapsed = app.sidebarCollapsed ?? !canExpandSidebar;
      left =
          (sidebarCollapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth) +
          24;
      right = app.playQueueOpen ? 364 : 24;
    } catch (_) {}
  }

  messenger?.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: duration,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(
        left,
        0,
        right,
        (clearance > 0 ? clearance + 8 : 16),
      ),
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
  // Wide windows keep the floating transport deck; phones and narrow windows
  // stack the capsule mini player above the tab bar.
  return usesDesktopShell(context) ? 112 : 84;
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
  showAppSnack(context, opened ? '已在文件管理器中打开' : '无法打开目录，请手动前往：$target');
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

/// Fades and lifts its child in on first mount. Used for hero surfaces so a
/// page arriving feels like it settled rather than snapped into place.
class RevealOnMount extends StatefulWidget {
  const RevealOnMount({
    super.key,
    required this.child,
    this.offset = const Offset(0, 0.03),
  });

  final Widget child;
  final Offset offset;

  @override
  State<RevealOnMount> createState() => _RevealOnMountState();
}

class _RevealOnMountState extends State<RevealOnMount> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.resolve(context, AppMotion.slow);
    return AnimatedSlide(
      offset: _shown ? Offset.zero : widget.offset,
      duration: duration,
      curve: AppMotion.curve,
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: duration,
        curve: AppMotion.curve,
        child: widget.child,
      ),
    );
  }
}
