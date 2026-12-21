import 'package:flutter/material.dart';

import '../theme.dart';
import 'app_sidebar.dart' show kSidebarCollapsedWidth, kSidebarExpandedWidth;
import 'brand_mark.dart';
import 'shell_panel.dart';

/// Quiet 60px strip across the top of the window. The brand sits in its own
/// cell over the rail, the content column carries the destination title, and
/// the right side keeps search and appearance actions within reach.
const double kShellTopBarHeight = 60;

class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.title,
    required this.sidebarCollapsed,
    required this.onToggleSidebar,
    required this.onSearch,
    required this.onShortcuts,
    required this.themeMode,
    required this.accentFromCover,
    required this.onThemeMode,
    required this.onToggleAccentFromCover,
  });

  final String title;
  final bool sidebarCollapsed;

  /// Null while the window is too narrow to expand the rail anyway.
  final VoidCallback? onToggleSidebar;
  final VoidCallback onSearch;
  final VoidCallback onShortcuts;

  /// `system`, `light` or `dark`, as stored in the settings.
  final String themeMode;
  final bool accentFromCover;
  final ValueChanged<String> onThemeMode;
  final VoidCallback onToggleAccentFromCover;

  @override
  Widget build(BuildContext context) {
    final brandWidth = sidebarCollapsed
        ? kSidebarCollapsedWidth
        : kSidebarExpandedWidth;
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 1020;
    return SizedBox(
      height: kShellTopBarHeight,
      child: ShellPanel(
        child: Row(
          children: [
            SizedBox(width: brandWidth, child: _brand(context)),
            Container(
              width: 1,
              color: context.subtleBorder.withValues(alpha: 0.65),
            ),
            const SizedBox(width: 8),
            _IconAction(
              icon: Icons.view_sidebar_rounded,
              tooltip: sidebarCollapsed ? '展开侧栏' : '收起侧栏',
              onTap: onToggleSidebar,
              dim: onToggleSidebar == null,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: scheme.onSurface.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
            Tooltip(
              message: '搜索 (Ctrl F)',
              child: _SearchPill(compact: compact, onTap: onSearch),
            ),
            const SizedBox(width: 6),
            _IconAction(
              icon: Icons.keyboard_alt_outlined,
              tooltip: '键盘快捷键 (F1)',
              onTap: onShortcuts,
            ),
            const SizedBox(width: 2),
            _ThemeAction(
              themeMode: themeMode,
              accentFromCover: accentFromCover,
              onThemeMode: onThemeMode,
              onToggleAccentFromCover: onToggleAccentFromCover,
            ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  /// Brand cell above the rail: mark plus wordmark when expanded, mark only
  /// when collapsed so it stays aligned with the nav icons below.
  Widget _brand(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (sidebarCollapsed) {
      return const Center(child: BrandMark(size: 32, radius: 11));
    }
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(
        children: [
          const BrandMark(size: 32, radius: 11),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '声屿',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  'Soundisle',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.7,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchPill extends StatefulWidget {
  const _SearchPill({required this.compact, required this.onTap});

  final bool compact;
  final VoidCallback onTap;

  @override
  State<_SearchPill> createState() => _SearchPillState();
}

class _SearchPillState extends State<_SearchPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.pill);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        height: 34,
        width: widget.compact ? 68 : 184,
        decoration: BoxDecoration(
          color: _hover
              ? scheme.primary.withValues(alpha: 0.08)
              : context.subtleFill,
          borderRadius: radius,
          border: Border.all(
            color: _hover
                ? scheme.primary.withValues(alpha: 0.35)
                : context.subtleBorder,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: widget.onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 0 : 12,
              ),
              child: Row(
                mainAxisAlignment: widget.compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: _hover ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  if (!widget.compact) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '搜索歌曲、歌手或歌单',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _KeyCap(label: 'Ctrl F'),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}

/// Quick colour switch in the header: the three theme modes plus the
/// cover-derived accent, so trying a scheme does not require walking into
/// settings and back.
class _ThemeAction extends StatefulWidget {
  const _ThemeAction({
    required this.themeMode,
    required this.accentFromCover,
    required this.onThemeMode,
    required this.onToggleAccentFromCover,
  });

  final String themeMode;
  final bool accentFromCover;
  final ValueChanged<String> onThemeMode;
  final VoidCallback onToggleAccentFromCover;

  @override
  State<_ThemeAction> createState() => _ThemeActionState();
}

class _ThemeActionState extends State<_ThemeAction> {
  bool _hover = false;

  static const _modes = <(String, String, IconData)>[
    ('system', '跟随系统', Icons.brightness_auto_rounded),
    ('light', '浅色', Icons.light_mode_rounded),
    ('dark', '深色', Icons.dark_mode_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = widget.accentFromCover
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: _hover ? 1 : 0.82);
    return PopupMenuButton<String>(
      tooltip: '配色',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      menuPadding: const EdgeInsets.all(6),
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: context.subtleBorder),
      ),
      onSelected: (value) {
        if (value == 'accent') {
          widget.onToggleAccentFromCover();
        } else {
          widget.onThemeMode(value);
        }
      },
      itemBuilder: (context) => [
        for (final mode in _modes)
          PopupMenuItem<String>(
            value: mode.$1,
            height: 38,
            child: _MenuRow(
              icon: mode.$3,
              label: mode.$2,
              selected: widget.themeMode == mode.$1,
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'accent',
          height: 38,
          child: _MenuRow(
            icon: Icons.palette_outlined,
            label: '强调色跟随封面',
            selected: widget.accentFromCover,
          ),
        ),
      ],
      child: AnimatedContainer(
        duration: AppMotion.fast,
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: _hover
              ? scheme.onSurface.withValues(alpha: 0.07)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Icon(Icons.palette_outlined, size: 18, color: ink),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.selected,
  });

  final IconData icon;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(
          icon,
          size: 17,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.primary : scheme.onSurface,
            ),
          ),
        ),
        if (selected)
          Icon(Icons.check_rounded, size: 16, color: scheme.primary),
      ],
    );
  }
}

class _IconAction extends StatefulWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.dim = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool dim;

  @override
  State<_IconAction> createState() => _IconActionState();
}

class _IconActionState extends State<_IconAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null && !widget.dim;
    final ink = enabled
        ? (widget.dim
              ? scheme.onSurface.withValues(alpha: 0.28)
              : scheme.onSurfaceVariant.withValues(alpha: _hover ? 1 : 0.82))
        : scheme.onSurface.withValues(alpha: 0.24);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _hover && enabled
                ? scheme.onSurface.withValues(alpha: 0.07)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: enabled ? widget.onTap : null,
              child: Icon(widget.icon, size: 18, color: ink),
            ),
          ),
        ),
      ),
    );
  }
}
