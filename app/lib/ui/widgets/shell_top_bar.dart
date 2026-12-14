import 'package:flutter/material.dart';

import '../theme.dart';
import 'app_sidebar.dart' show kSidebarCollapsedWidth, kSidebarExpandedWidth;
import 'brand_mark.dart';

/// Full-width strip that owns the window-level toolbar, the way Nuclear's
/// header does: brand at the far left, search in the middle, window actions on
/// the right, and nothing else competing for the eye.
///
/// It spans the sidebar too, so the bar reads as one horizontal instrument
/// instead of a page heading. That is also why the page title left it: every
/// page already draws its own heading, and a breadcrumb here only repeated it.
/// Putting search inline means the shortcut (Ctrl F), the icon and the field
/// are the same entry, so there is no "search page or a text box?" ambiguity.
class ShellTopBar extends StatefulWidget {
  const ShellTopBar({
    super.key,
    required this.sidebarCollapsed,
    required this.onToggleSidebar,
    required this.showSearch,
    required this.canGoBack,
    required this.onBack,
    required this.onSubmitSearch,
    required this.onShortcuts,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final bool sidebarCollapsed;
  final VoidCallback? onToggleSidebar;
  /// False on the search tab, whose page owns a full-width field: two inputs
  /// in one window would only raise the question of which one to use.
  final bool showSearch;
  final bool canGoBack;
  final VoidCallback onBack;
  final ValueChanged<String> onSubmitSearch;
  final VoidCallback onShortcuts;
  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  State<ShellTopBar> createState() => ShellTopBarState();
}

class ShellTopBarState extends State<ShellTopBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Ctrl F lands in this field rather than in a page: the bar is the search.
  void focusSearch() {
    _focus.requestFocus();
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  void _submit(String raw) {
    final query = raw.trim();
    if (query.isEmpty) return;
    _focus.unfocus();
    widget.onSubmitSearch(query);
  }

  @override
  Widget build(BuildContext context) {
    final collapsed = widget.sidebarCollapsed;
    final brandWidth =
        collapsed ? kSidebarCollapsedWidth : kSidebarExpandedWidth;
    return Container(
      height: 54,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(bottom: BorderSide(color: context.neutral(0.06))),
      ),
      child: Row(
        children: [
          SizedBox(width: brandWidth, child: _brand(context, collapsed)),
          Container(width: 1, color: context.neutral(0.06)),
          Expanded(
            child: Row(
              children: [
                const SizedBox(width: 10),
                _IconAction(
                  icon: Icons.arrow_back_rounded,
                  tooltip: '返回 (Esc)',
                  onTap: widget.canGoBack ? widget.onBack : null,
                  dim: !widget.canGoBack,
                ),
                const SizedBox(width: 10),
                if (widget.showSearch)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: _searchField(context),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                const SizedBox(width: 10),
                _IconAction(
                  icon: Icons.keyboard_rounded,
                  tooltip: '键盘快捷键 (F1)',
                  onTap: widget.onShortcuts,
                ),
                _IconAction(
                  icon: Icons.queue_music_rounded,
                  tooltip: widget.queueOpen
                      ? '收起播放队列 (Ctrl P)'
                      : '展开播放队列 (Ctrl P)',
                  active: widget.queueOpen,
                  onTap: widget.onToggleQueue,
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _brand(BuildContext context, bool collapsed) {
    return Padding(
      padding: EdgeInsets.only(left: collapsed ? 8 : 14, right: 6),
      child: Row(
        children: [
          BrandMark(size: collapsed ? 30 : 26, radius: collapsed ? 10 : 9),
          if (!collapsed) ...[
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
          const Spacer(),
          if (widget.onToggleSidebar != null)
            _IconAction(
              icon: collapsed
                  ? Icons.keyboard_double_arrow_right_rounded
                  : Icons.keyboard_double_arrow_left_rounded,
              tooltip: collapsed ? '展开侧栏' : '收起侧栏',
              size: 26,
              iconSize: 16,
              onTap: widget.onToggleSidebar,
            ),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    return SizedBox(
      height: 32,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        textInputAction: TextInputAction.search,
        onSubmitted: _submit,
        style: TextStyle(fontSize: 13, color: context.neutral(0.9)),
        cursorHeight: 15,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: context.neutral(0.045),
          hintText: '搜索歌曲、艺人、专辑',
          hintStyle: TextStyle(fontSize: 12.5, color: context.neutral(0.3)),
          contentPadding: const EdgeInsets.only(top: 8, bottom: 8),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 16,
            color: context.neutral(0.42),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: 32,
          ),
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(
              'Ctrl F',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: context.neutral(0.32),
              ),
            ),
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 32,
          ),
          border: _fieldBorder(context.neutral(0.07)),
          enabledBorder: _fieldBorder(context.neutral(0.07)),
          focusedBorder: _fieldBorder(AppColors.accent.withValues(alpha: 0.55)),
        ),
      ),
    );
  }

  OutlineInputBorder _fieldBorder(Color color) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: color),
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
    this.size = 30,
    this.iconSize = 17,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;
  final bool dim;
  final double size;
  final double iconSize;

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
              width: widget.size,
              height: widget.size,
              child: Icon(widget.icon, size: widget.iconSize, color: ink),
            ),
          ),
        ),
      ),
    );
  }
}