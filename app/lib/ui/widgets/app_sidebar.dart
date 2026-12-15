import 'package:flutter/material.dart';

import '../theme.dart';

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
/// Expanded: 34px nav rows with a 2px accent edge and a bottom block holding
/// the deck (agent) above 设置. Collapsed: the same content as 46px icon
/// targets inside a 78px rail. The brand lives in the window header, which
/// spans this column, so the rail starts straight at the destinations.
///
/// The rail's collapse control lives in the header's toolbar, on the content
/// side of the divider, so this column holds only the destinations.
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.index,
    required this.collapsed,
    required this.onSelect,
    required this.onOpenAgent,
  });

  final int index;
  final bool collapsed;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpenAgent;

  /// Destinations in rail order, each pointing at its page index in the shell.
  /// Kept explicit so the visual order (榜单 · 歌单 · 搜索 · 音乐库) can differ
  /// from the page order without a second mapping table.
  static const _destinations = <(IconData, String, int)>[
    (Icons.leaderboard_rounded, '榜单', 0),
    (Icons.queue_music_rounded, '歌单', 5),
    (Icons.search_rounded, '搜索', 1),
    (Icons.library_music_rounded, '音乐库', 2),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: collapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth,
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          const SizedBox(height: 10),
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
                      selected: index == _destinations[i].$3,
                      collapsed: collapsed,
                      onTap: () => onSelect(_destinations[i].$3),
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

  Widget _deck(BuildContext context) {
    return _DeckButton(
      icon: Icons.smart_toy_rounded,
      label: collapsed ? null : 'Agent',
      tooltip: 'Agent 接入',
      onTap: onOpenAgent,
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
/// tall, hairline, 12px label); without one it is a 30px square, which is all
/// 78px of rail can hold.
class _DeckButton extends StatefulWidget {
  const _DeckButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String? label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_DeckButton> createState() => _DeckButtonState();
}

class _DeckButtonState extends State<_DeckButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final iconInk = context.neutral(_hover ? 0.85 : 0.55);
    final labelInk = context.neutral(_hover ? 0.9 : 0.72);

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
                  // The deck is a single full-width row, so the icon and label
                  // take the nav rows' 11px indent instead of centring.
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
                        ],
                      ),
                    )
                  : Center(
                      child: Icon(widget.icon, size: 15, color: iconInk),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}