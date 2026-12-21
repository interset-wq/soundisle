import 'package:flutter/material.dart';

import '../theme.dart';
import 'shell_panel.dart';

/// Sidebar widths for the wide desktop shell.
const double kSidebarExpandedWidth = 236;
const double kSidebarCollapsedWidth = 78;

/// Below this window width the sidebar is forced into the collapsed rail.
const double kSidebarAutoCollapseWidth = 1120;

/// Persistent navigation column for the wide desktop shell.
///
/// Destinations are soft rounded pills with an accent-tinted active state.
/// The Agent entry lives in a subtle card above Settings so the shell reads as
/// navigation first and tooling second.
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
  static const _destinations = <(IconData, String, int)>[
    (Icons.leaderboard_rounded, '榜单', 0),
    (Icons.queue_music_rounded, '歌单', 3),
    (Icons.library_music_rounded, '我的', 1),
    (Icons.build_circle_rounded, '工具', 4),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.normal),
      curve: AppMotion.curve,
      width: collapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth,
      child: ShellPanel(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  collapsed ? 10 : 12,
                  12,
                  collapsed ? 10 : 12,
                  12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!collapsed) ...[
                      Padding(
                        padding: const EdgeInsets.only(left: 12, bottom: 8),
                        child: Text(
                          '发现',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                      ),
                    ],
                    for (var i = 0; i < _destinations.length; i++) ...[
                      if (i == 2 && !collapsed) ...[
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.only(left: 12, bottom: 8),
                          child: Text(
                            '音乐库',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                        ),
                      ],
                      _NavItem(
                        icon: _destinations[i].$1,
                        label: _destinations[i].$2,
                        selected: index == _destinations[i].$3,
                        collapsed: collapsed,
                        onTap: () => onSelect(_destinations[i].$3),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                collapsed ? 10 : 12,
                0,
                collapsed ? 10 : 12,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DeckButton(
                    icon: Icons.auto_awesome_rounded,
                    label: collapsed ? null : 'Agent',
                    subtitle: collapsed ? null : 'CLI · MCP · Skill',
                    tooltip: 'Agent 接入',
                    onTap: onOpenAgent,
                  ),
                  const SizedBox(height: 8),
                  _NavItem(
                    icon: Icons.settings_rounded,
                    label: '设置',
                    selected: index == 2,
                    collapsed: collapsed,
                    onTap: () => onSelect(2),
                  ),
                ],
              ),
            ),
          ],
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
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final radius = BorderRadius.circular(AppRadius.md);
    final Color fill = selected
        ? scheme.primary.withValues(alpha: 0.14)
        : _hover
        ? scheme.onSurface.withValues(alpha: 0.05)
        : Colors.transparent;
    final Color ink = selected
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: _hover ? 1 : 0.9);

    final Widget button = AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.fast),
      height: widget.collapsed ? 44 : 42,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: Border.all(
          color: selected
              ? scheme.primary.withValues(alpha: 0.26)
              : Colors.transparent,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: widget.onTap,
          child: widget.collapsed
              ? Center(child: Icon(widget.icon, size: 20, color: ink))
              : Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(widget.icon, size: 19, color: ink),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? scheme.onSurface : ink,
                        ),
                      ),
                    ),
                    if (selected)
                      Container(
                        width: 4,
                        height: 18,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [scheme.primary, AppColors.accentAlt],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Tooltip(
          message: widget.collapsed ? widget.label : '',
          waitDuration: const Duration(milliseconds: 400),
          child: button,
        ),
      ),
    );
  }
}

/// The deck's single Agent entry: a soft card with a small gradient spark icon.
class _DeckButton extends StatefulWidget {
  const _DeckButton({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String? label;
  final String? subtitle;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_DeckButton> createState() => _DeckButtonState();
}

class _DeckButtonState extends State<_DeckButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelled = widget.label != null;
    final radius = BorderRadius.circular(AppRadius.lg);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.fast),
          height: labelled ? 58 : 44,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: _hover
                  ? scheme.primary.withValues(alpha: 0.35)
                  : context.subtleBorder,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                scheme.primary.withValues(alpha: _hover ? 0.16 : 0.1),
                scheme.secondary.withValues(alpha: _hover ? 0.12 : 0.06),
              ],
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: radius,
              onTap: widget.onTap,
              child: labelled
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              gradient: context.accentGradient,
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                            ),
                            child: Icon(
                              widget.icon,
                              size: 17,
                              color: AppColors.onAccent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.label!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                if (widget.subtitle != null)
                                  Text(
                                    widget.subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.8,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  : Center(
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          gradient: context.accentGradient,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Icon(
                          widget.icon,
                          size: 17,
                          color: AppColors.onAccent,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
