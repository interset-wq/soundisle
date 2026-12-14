import 'package:flutter/material.dart';

import '../theme.dart';
import 'brand_mark.dart';

/// Sidebar widths. The wide form is the one the mockups describe; the narrow
/// one is the old rail, kept because windows between 920 and 1180 cannot give
/// 236px to the sidebar and still show a usable grid.
const double kSidebarExpandedWidth = 236;
const double kSidebarCollapsedWidth = 78;

/// Below this window width the sidebar is forced into the collapsed rail.
///
/// 236 sidebar + 340 queue + a usable grid needs roughly this much; the
/// Windows build at 150% scaling reaches it only when maximised on a 1080p
/// panel, which is exactly when the extra labels are worth their width.
const double kSidebarAutoCollapseWidth = 1120;

/// Persistent navigation column for the wide desktop shell.
///
/// Expanded: brand row, 34px nav rows with a 2px accent edge, and a bottom
/// block holding the deck (agent + shortcuts) above 设置. Collapsed: the same
/// content as 46px icon targets inside a 78px rail.
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.index,
    required this.collapsed,
    required this.onSelect,
    required this.onOpenAgent,
    this.onToggleCollapsed,
  });

  final int index;
  final bool collapsed;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpenAgent;

  /// Null hides the expand/collapse control (too narrow to expand anyway).
  final VoidCallback? onToggleCollapsed;

  static const _destinations = <(IconData, String)>[
    (Icons.home_rounded, '首页'),
    (Icons.search_rounded, '搜索'),
    (Icons.library_music_rounded, '音乐库'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: collapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth,
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          _header(context),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _destinations.length; i++)
                    _NavItem(
                      icon: _destinations[i].$1,
                      label: _destinations[i].$2,
                      selected: index == i,
                      collapsed: collapsed,
                      onTap: () => onSelect(i),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(collapsed ? 0 : 12, 0, collapsed ? 0 : 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _deck(context),
                const SizedBox(height: 6),
                _NavItem(
                  icon: Icons.settings_rounded,
                  label: '设置',
                  selected: index == 3,
                  collapsed: collapsed,
                  onTap: () => onSelect(3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Column(
          children: [
            const BrandMark(size: 34, radius: 11),
            if (onToggleCollapsed != null) ...[
              const SizedBox(height: 4),
              _ExpandButton(onTap: onToggleCollapsed!),
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          const BrandMark(size: 30, radius: 10),
          const SizedBox(width: 9),
          const Text(
            '声屿',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          const Spacer(),
          if (onToggleCollapsed != null)
            _CollapseButton(onTap: onToggleCollapsed!),
        ],
      ),
    );
  }

  Widget _deck(BuildContext context) {
    return _DeckButton(
      icon: Icons.smart_toy_rounded,
      label: collapsed ? null : 'Agent',
      tooltip: 'Agent 接入（设置 · Agent 接入）',
      statusDot: true,
      onTap: onOpenAgent,
    );
  }
}

class _CollapseButton extends StatefulWidget {
  const _CollapseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CollapseButton> createState() => _CollapseButtonState();
}

class _CollapseButtonState extends State<_CollapseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return _ToggleButton(
      icon: Icons.keyboard_double_arrow_left_rounded,
      tooltip: '收起侧栏',
      onTap: widget.onTap,
      hovered: _hover,
      onHover: (value) => setState(() => _hover = value),
    );
  }
}

/// The only way back out of the collapsed rail, so it is always drawn while
/// the window is wide enough to expand.
class _ExpandButton extends StatefulWidget {
  const _ExpandButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ExpandButton> createState() => _ExpandButtonState();
}

class _ExpandButtonState extends State<_ExpandButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return _ToggleButton(
      icon: Icons.keyboard_double_arrow_right_rounded,
      tooltip: '展开侧栏',
      onTap: widget.onTap,
      hovered: _hover,
      onHover: (value) => setState(() => _hover = value),
    );
  }
}

class _ToggleButton extends StatelessWidget {
  const _ToggleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.hovered,
    required this.onHover,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool hovered;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: Material(
          color: hovered ? context.neutral(0.05) : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: onTap,
            child: SizedBox(
              width: 26,
              height: 26,
              child: Icon(icon, size: 16, color: context.neutral(hovered ? 0.8 : 0.4)),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.collapsed,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final Color fill = selected
        ? AppColors.accent.withValues(alpha: 0.09)
        : _hover
        ? context.neutral(0.05)
        : Colors.transparent;
    final Color ink = selected
        ? AppColors.accent
        : context.neutral(_hover ? 0.86 : 0.62);

    final Widget content;
    if (widget.collapsed) {
      content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
          child: Material(
            color: fill,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: widget.onTap,
              child: SizedBox(
                width: 46,
                height: 34,
                child: Icon(widget.icon, size: 19, color: ink),
              ),
            ),
          ),
        ),
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onTap,
            child: SizedBox(
              height: 34,
              child: Row(
                children: [
                  // 2px accent edge, inset like the mockup's nav rows.
                  Container(
                    width: 2,
                    height: 16,
                    margin: const EdgeInsets.only(right: 9),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                  Icon(widget.icon, size: 18, color: ink),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: widget.collapsed ? widget.label : '',
        waitDuration: const Duration(milliseconds: 400),
        child: content,
      ),
    );
  }
}

/// The deck's single Agent entry. With a label it spans the sidebar (31px
/// tall, hairline, 12px label, accent ready dot on the right edge); without
/// one it is a 30px square, which is all 78px of rail can hold.
class _DeckButton extends StatefulWidget {
  const _DeckButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.statusDot = false,
  });

  final IconData icon;
  final String? label;
  final String tooltip;
  final VoidCallback onTap;
  final bool statusDot;

  @override
  State<_DeckButton> createState() => _DeckButtonState();
}

class _DeckButtonState extends State<_DeckButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final iconInk = context.neutral(_hover ? 0.85 : 0.55);
    final labelInk = context.neutral(_hover ? 0.9 : 0.72);
    final dot = widget.statusDot
        ? Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: AppColors.accent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.6),
                  blurRadius: 6,
                ),
              ],
            ),
          )
        : const SizedBox.shrink();

    final labelled = widget.label != null;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: _hover ? context.neutral(0.05) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onTap,
            child: Container(
              height: 31,
              width: labelled ? null : 30,
              decoration: BoxDecoration(
                border: Border.all(color: context.neutral(_hover ? 0.13 : 0.08)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: labelled
                  // Now that the deck is a single full-width row, the icon and
                  // label share the nav rows' 11px indent and the ready dot
                  // rides the far edge as a status light.
                  ? Padding(
                      padding: const EdgeInsets.only(left: 11, right: 10),
                      child: Row(
                        children: [
                          Icon(widget.icon, size: 15, color: iconInk),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              widget.label!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: labelInk,
                              ),
                            ),
                          ),
                          if (widget.statusDot) dot,
                        ],
                      ),
                    )
                  : Stack(
                      children: [
                        Center(
                          child: Icon(widget.icon, size: 15, color: iconInk),
                        ),
                        if (widget.statusDot)
                          Positioned(right: 4, top: 4, child: dot),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}