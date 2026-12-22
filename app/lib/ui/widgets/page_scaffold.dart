import 'package:flutter/material.dart';

import '../responsive.dart';
import '../theme.dart';
import 'mini_player.dart';

/// The shared frame for every pushed page (downloads, playlists, collections,
/// charts). Inside the desktop shell it only draws a compact action row,
/// because the sidebar, dock and transport bar already provide the chrome.
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.toolbar,
    this.header,
    this.floatingActionButton,
    this.maxWidth = kListMaxWidth,
    this.scrollHeader = false,
    required this.child,
  });

  final String title;
  final String? subtitle;

  /// Replaces the plain heading block, for pages whose identity is a cover
  /// (a collection or a playlist) rather than a word.
  final Widget? header;

  final Widget? floatingActionButton;

  /// 34x34 icon buttons, right aligned in the head row.
  final List<Widget> actions;

  /// A control row (filters, segmented tabs) pinned under the heading.
  final Widget? toolbar;

  final double maxWidth;

  /// When true the heading and toolbar scroll away with the page content
  /// instead of staying pinned, leaving more room on small windows.
  final bool scrollHeader;

  final Widget child;

  Widget _heading(BuildContext context) {
    if (header != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
        child: header,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _toolbar() {
    if (toolbar == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Align(alignment: Alignment.centerLeft, child: toolbar),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inShell = usesDesktopShell(context);
    final scheme = Theme.of(context).colorScheme;
    final topBar = SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 10),
          if (Navigator.of(context).canPop())
            IconButton(
              tooltip: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: scheme.surfaceContainerHigh.withValues(
                  alpha: 0.7,
                ),
                foregroundColor: scheme.onSurface,
              ),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
            ),
          const Spacer(),
          for (final action in actions) ...[action, const SizedBox(width: 4)],
          const SizedBox(width: 12),
        ],
      ),
    );
    return Scaffold(
      bottomNavigationBar: inShell ? null : const PageMiniPlayer(),
      floatingActionButton: floatingActionButton,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            topBar,
            Expanded(
              child: ContentFrame(
                maxWidth: maxWidth,
                child: scrollHeader
                    ? NestedScrollView(
                        headerSliverBuilder: (context, _) => [
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [_heading(context), _toolbar()],
                            ),
                          ),
                        ],
                        body: child,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _heading(context),
                          if (toolbar != null) _toolbar(),
                          Expanded(child: child),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet 34px icon button for the head row.
class HeadAction extends StatelessWidget {
  const HeadAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 18, color: context.neutral(0.62)),
    );
  }
}

/// A 34px pill used by filter rows so every page uses one chip height.
class PagePill extends StatelessWidget {
  const PagePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final ink = selected ? AppColors.onAccent : context.neutral(0.58);
    return ChoiceChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: ink,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 6),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 11,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: selected
                    ? AppColors.onAccent.withValues(alpha: 0.78)
                    : context.neutral(0.36),
              ),
            ),
          ],
        ],
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      // 4px vertical padding keeps the visual chip compact while giving it a
      // ~40dp touch height on phones.
      labelPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      side: BorderSide(
        color: selected ? Colors.transparent : context.subtleBorder,
      ),
      selectedColor: accent,
      backgroundColor: context.subtleFill,
    );
  }
}
