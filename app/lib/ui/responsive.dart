import 'package:flutter/material.dart';

/// Shared layout breakpoints for phone and desktop windows.
abstract final class AppBreakpoints {
  /// Above this width list pages may switch to multi-column layouts.
  static const double desktop = 900;

  /// Above this width the shell also docks the queue and the transport bar.
  /// Kept slightly wider than [desktop] so the rail, content and queue still
  /// fit on small laptop windows.
  static const double shell = 920;

  /// Above this width list pages use multi-column layouts where possible.
  static const double wide = 1100;
}

/// Content width caps. At the default desktop window these are inactive; they
/// only kick in when the window is maximized on a large monitor.
const double kHomeMaxWidth = 1360;
const double kListMaxWidth = 1200;
const double kSettingsMaxWidth = 900;

/// Height of one dense [SongTile] row.
const double kSongRowExtent = 58;

/// A dense song-row height that grows with the user's text scale, so
/// large-font phones do not clip the title/artist column.
///
/// It adds the growth of the two text lines instead of scaling the extent
/// itself: Android's non-linear font scaler grows large values much less than
/// small text, which underestimated the needed height.
double songRowExtent(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  final growth = (scaler.scale(14) - 14) + (scaler.scale(11.5) - 11.5);
  if (growth <= 0) return kSongRowExtent;
  return (kSongRowExtent + growth + 4).clamp(kSongRowExtent, 110.0);
}

/// Whether the app is using the wide desktop shell, which owns the navigation
/// rail, the docked queue and the bottom transport bar. Pages rendered inside
/// it must not add their own mini player.
bool usesDesktopShell(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= AppBreakpoints.shell;

/// Phone/tablet platforms have no hover pointer, so hover-only affordances
/// (row actions, menus) must stay visible there.
bool isMobilePlatform(BuildContext context) {
  final platform = Theme.of(context).platform;
  return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
}

/// Song lists use two columns once the desktop shell is active, so the right
/// half of the window is not left empty.
int songListColumns(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop ? 2 : 1;

/// Centers page content and caps its width on large windows.
///
/// The child keeps the full available height, so scroll views and columns with
/// [Expanded] children still work normally.
class ContentFrame extends StatelessWidget {
  const ContentFrame({
    super.key,
    required this.child,
    this.maxWidth = kListMaxWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Horizontal space between the window edge and centered content.
double contentSideInset(BuildContext context, double maxWidth) {
  final width = MediaQuery.sizeOf(context).width;
  return width > maxWidth ? (width - maxWidth) / 2 : 0;
}
