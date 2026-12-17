import 'package:flutter/material.dart';

import '../theme.dart';
import 'app_sidebar.dart' show kSidebarCollapsedWidth, kSidebarExpandedWidth;
import 'brand_mark.dart';

/// Quiet 48px strip across the top of the window, in the spirit of Doubao's
/// desktop header: the brand sits in its own cell over the rail, the content
/// area gets a small centred title with the window actions pinned right, and
/// nothing else competes for attention.
///
/// Search is an icon action, not a permanent text field: a text box in the
/// header competed with the page's own input and stole width from every page.
/// Height of the shell header. The queue dock matches it so the two top
/// rows line up.
const double kShellTopBarHeight = 48;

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
    final brandWidth =
        sidebarCollapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth;
    return Container(
      height: kShellTopBarHeight,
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
            icon: Icons.search_rounded,
            tooltip: '搜索 (Ctrl F)',
            onTap: onSearch,
          ),
          _IconAction(
            icon: Icons.keyboard_rounded,
            tooltip: '键盘快捷键 (F1)',
            onTap: onShortcuts,
          ),
          _ThemeAction(
            themeMode: themeMode,
            accentFromCover: accentFromCover,
            onThemeMode: onThemeMode,
            onToggleAccentFromCover: onToggleAccentFromCover,
          ),
          const SizedBox(width: 8),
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

  static const _modes = <(String, String)>[
    ('system', '跟随系统'),
    ('light', '浅色'),
    ('dark', '深色'),
  ];

  @override
  Widget build(BuildContext context) {
    final ink = widget.accentFromCover
        ? AppColors.accent
        : context.neutral(_hover ? 0.85 : 0.52);
    return PopupMenuButton<String>(
      tooltip: '配色',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
              label: mode.$2,
              selected: widget.themeMode == mode.$1,
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'accent',
          height: 38,
          child: _MenuRow(
            label: '强调色跟随封面',
            selected: widget.accentFromCover,
          ),
        ),
      ],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: _hover ? context.neutral(0.06) : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(Icons.palette_outlined, size: 17, color: ink),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.label,
    required this.selected,
  });

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: selected
              ? Icon(Icons.check_rounded, size: 15, color: AppColors.accent)
              : null,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: context.neutral(selected ? 0.92 : 0.72),
            ),
          ),
        ),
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
    final enabled = widget.onTap != null;
    final Color ink;
    if (!enabled || widget.dim) {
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