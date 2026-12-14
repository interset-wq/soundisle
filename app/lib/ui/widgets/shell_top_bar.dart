import 'package:flutter/material.dart';

import '../theme.dart';

/// Shared 44px strip above the content area of the wide shell.
///
/// Pages keep their own headings, so the left side stays a quiet breadcrumb and
/// the right side is the one place that always holds the window-level actions:
/// search, keyboard shortcuts, and the queue dock. Without it the shortcut
/// entry only existed in the sidebar deck, which read like a per-page control.
class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.title,
    required this.onSearch,
    required this.onShortcuts,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final String title;
  final VoidCallback onSearch;
  final VoidCallback onShortcuts;
  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 22, right: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.neutral(0.05))),
      ),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.neutral(0.7),
            ),
          ),
          const Spacer(),
          _TopAction(
            icon: Icons.search_rounded,
            tooltip: '搜索 (Ctrl F)',
            onTap: onSearch,
          ),
          _TopAction(
            icon: Icons.keyboard_rounded,
            tooltip: '键盘快捷键 (F1)',
            onTap: onShortcuts,
          ),
          _TopAction(
            icon: Icons.queue_music_rounded,
            tooltip: queueOpen ? '收起播放队列 (Ctrl P)' : '展开播放队列 (Ctrl P)',
            active: queueOpen,
            onTap: onToggleQueue,
          ),
        ],
      ),
    );
  }
}

class _TopAction extends StatefulWidget {
  const _TopAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  State<_TopAction> createState() => _TopActionState();
}

class _TopActionState extends State<_TopAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ink = widget.active
        ? AppColors.accent
        : context.neutral(_hover ? 0.85 : 0.5);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: _hover ? context.neutral(0.06) : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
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