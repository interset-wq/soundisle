import 'package:flutter/material.dart';

import '../responsive.dart';
import '../theme.dart';
import 'mini_player.dart';

/// The shared frame for every pushed page (downloads, playlists, collections,
/// charts).
///
/// Before this existed each page assembled its own `AppBar`, bottom mini player
/// and `ContentFrame`, so they disagreed on paddings, title sizes and whether a
/// back button appeared at all. The frame is shell-aware: inside the desktop
/// shell it only draws a compact 44px action row, because the sidebar, dock and
/// transport bar already provide the surrounding chrome.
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
    required this.child,
  });

  final String title;
  final String? subtitle;

  /// Replaces the plain heading block, for pages whose identity is a cover
  /// (a collection or a playlist) rather than a word.
  final Widget? header;

  final Widget? floatingActionButton;

  /// 30x30 icon buttons, right aligned in the head row.
  final List<Widget> actions;

  /// A control row (filters, segmented tabs) pinned under the heading.
  final Widget? toolbar;

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inShell = usesDesktopShell(context);
    return Scaffold(
      // The shell owns the transport bar; a phone-sized route needs its own.
      bottomNavigationBar: inShell ? null : const PageMiniPlayer(),
      floatingActionButton: floatingActionButton,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  if (Navigator.of(context).canPop())
                    _HeadButton(
                      tooltip: '返回',
                      icon: Icons.arrow_back_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  const Spacer(),
                  for (final action in actions) ...[
                    action,
                    const SizedBox(width: 2),
                  ],
                  const SizedBox(width: 8),
                ],
              ),
            ),
            Expanded(
              child: ContentFrame(
                maxWidth: maxWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (header != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
                        child: header,
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 2, 24, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                            if (subtitle != null && subtitle!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                subtitle!,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: context.neutral(0.4),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (toolbar != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: toolbar,
                        ),
                      ),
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

/// A quiet 30px icon button for the head row.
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
  Widget build(BuildContext context) => _HeadButton(
    tooltip: tooltip,
    icon: icon,
    onTap: onTap,
  );
}

class _HeadButton extends StatelessWidget {
  const _HeadButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        radius: 18,
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 18, color: context.neutral(0.6)),
        ),
      ),
    );
  }
}

/// A 30px pill used by the pages' filter rows, so downloads, playlists and
/// charts stop using three different chip heights.
///
/// Built on the built-in [ChoiceChip]: hover, press and focus states come from
/// Material instead of being hand-drawn here.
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
    return ChoiceChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? accent : context.neutral(0.58),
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
                    ? accent.withValues(alpha: 0.75)
                    : context.neutral(0.32),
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
      labelPadding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(
        color: selected ? accent.withValues(alpha: 0.32) : Colors.transparent,
      ),
      selectedColor: accent.withValues(alpha: 0.1),
      backgroundColor: context.neutral(0.04),
    );
  }
}