import 'package:flutter/material.dart';

import '../theme.dart';
import 'app_sidebar.dart' show kSidebarCollapsedWidth, kSidebarExpandedWidth;
import 'brand_mark.dart';

/// Quiet 48px strip across the top of the window, in the spirit of Doubao's
/// desktop header: the brand sits in its own cell over the rail, the content
/// area gets a small centred title with the window actions pinned right, and
/// nothing else competes for attention.
///
/// There is deliberately no search field. Search is a destination (rail item,
/// Ctrl F), not a permanent widget: a text box in the header competed with the
/// page's own input on the search tab and stole width from every other page.
class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.title,
    required this.sidebarCollapsed,
    required this.onToggleSidebar,
    required this.onShortcuts,
    required this.queueOpen,
    required this.onToggleQueue,
    this.trailingWidth = 0,
  });

  final String title;
  final bool sidebarCollapsed;

  /// Null while the window is too narrow to expand the rail anyway.
  final VoidCallback? onToggleSidebar;
  final VoidCallback onShortcuts;
  final bool queueOpen;
  final VoidCallback onToggleQueue;

  /// Width of the queue dock when it is open. The bar reserves it so the
  /// title and the actions stay centred over the content column instead of
  /// drifting over the dock, which has its own header row.
  final double trailingWidth;

  @override
  Widget build(BuildContext context) {
    final brandWidth =
        sidebarCollapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(bottom: BorderSide(color: context.neutral(0.055))),
      ),
      child: Row(
        children: [
          SizedBox(width: brandWidth, child: _brand(context)),
          Container(width: 1, color: context.neutral(0.055)),
          const SizedBox(width: 8),
          _IconAction(
            icon: Icons.view_sidebar_rounded,
            tooltip: sidebarCollapsed ? '展开侧栏' : '收起侧栏',
            onTap: onToggleSidebar,
            dim: onToggleSidebar == null,
          ),
          Expanded(
            child: Center(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: context.neutral(0.62),
                ),
              ),
            ),
          ),
          _IconAction(
            icon: Icons.keyboard_rounded,
            tooltip: '键盘快捷键 (F1)',
            onTap: onShortcuts,
          ),
          _IconAction(
            icon: Icons.queue_music_rounded,
            tooltip: queueOpen ? '收起播放队列 (Ctrl P)' : '展开播放队列 (Ctrl P)',
            active: queueOpen,
            onTap: onToggleQueue,
          ),
          const SizedBox(width: 8),
          if (trailingWidth > 0) ...[
            Container(width: 1, color: context.neutral(0.055)),
            SizedBox(width: trailingWidth),
          ],
        ],
      ),
    );
  }

  /// The logo alone when the rail is narrow: centring it keeps it on the same
  /// column as the nav icons below, which a chevron sharing the cell broke.
  Widget _brand(BuildContext context) {
    if (sidebarCollapsed) {
      return const Center(child: BrandMark(size: 30, radius: 10));
    }
    return Padding(
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: Row(
        children: [
          const BrandMark(size: 26, radius: 9),
          const SizedBox(width: 9),
          Text(
            '声屿',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: context.neutral(0.92),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconAction extends StatefulWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.dim = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;
  final bool dim;

  @override
  State<_IconAction> createState() => _IconActionState();
}

class _IconActionState extends State<_IconAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final Color ink;
    if (widget.active) {
      ink = AppColors.accent;
    } else if (!enabled || widget.dim) {
      ink = context.neutral(0.22);
    } else {
      ink = context.neutral(_hover ? 0.85 : 0.52);
    }
    final radius = BorderRadius.circular(7);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: _hover && enabled ? context.neutral(0.06) : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: widget.onTap,
            child: SizedBox(
              width: 30,
              height: 30,
              child: Icon(widget.icon, size: 17, color: ink),
            ),
          ),
        ),
      ),
    );
  }
}