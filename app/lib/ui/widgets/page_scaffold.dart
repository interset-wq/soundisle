import 'package:flutter/material.dart';

import '../responsive.dart';
import '../theme.dart';
import 'cover_art.dart';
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

/// Artwork-led identity header shared by playlist, album and local collection
/// pages: artwork on the left, an accent type pill, title and metadata on the
/// right. Keeping one primitive stops detail pages from drifting apart.
class DetailHeroHeader extends StatelessWidget {
  const DetailHeroHeader({
    super.key,
    required this.title,
    required this.eyebrow,
    required this.meta,
    this.cover = '',
    this.coverSeed,
    this.coverIcon = Icons.queue_music_rounded,
  });

  final String title;
  final String eyebrow;
  final String meta;
  final String cover;
  final String? coverSeed;
  final IconData coverIcon;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        CoverArt(
          url: cover,
          size: 108,
          radius: 22,
          seed: coverSeed ?? title,
          icon: coverIcon,
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  eyebrow,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ).copyWith(color: AppColors.accent),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  height: 1.18,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.neutral(0.45)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Primary stadium action for detail headers (playlist, collection, artist).
class PlayAllButton extends StatelessWidget {
  const PlayAllButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = Icons.play_arrow_rounded,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      ),
      icon: Icon(icon, size: 20),
      label: Text(label),
    );
  }
}

/// Quiet companion to [PlayAllButton] (shuffle / open) with the same height.
class SecondaryPillButton extends StatelessWidget {
  const SecondaryPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.accentSide = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool accentSide;

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      shape: const StadiumBorder(),
      side: BorderSide(
        color: accentSide
            ? AppColors.accent.withValues(alpha: 0.38)
            : context.subtleBorder,
      ),
      foregroundColor: accentSide ? AppColors.accent : context.neutral(0.72),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    );
    if (icon == null) {
      return OutlinedButton(
        onPressed: onPressed,
        style: style,
        child: Text(label),
      );
    }
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: style,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}

/// Rank numeral for numbered track rows; the top three use the accent.
class RankNumber extends StatelessWidget {
  const RankNumber({super.key, required this.rank, this.width = 24});

  final int rank;
  final double width;

  @override
  Widget build(BuildContext context) {
    final top = rank <= 3;
    return SizedBox(
      width: width,
      child: Text(
        '$rank',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: top ? 14 : 11.5,
          fontWeight: top ? FontWeight.w800 : FontWeight.w500,
          color: top ? AppColors.accent : context.neutral(0.28),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Compact overflow button used as the trailing action of track rows.
class TrackMoreButton extends StatelessWidget {
  const TrackMoreButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: '更多',
      icon: Icon(
        Icons.more_horiz_rounded,
        size: 19,
        color: context.neutral(0.4),
      ),
      onPressed: onTap,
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
