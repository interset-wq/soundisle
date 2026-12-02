import 'package:flutter/material.dart';

/// Shared layout breakpoints for phone and desktop windows.
abstract final class AppBreakpoints {
  /// Above this width the shell switches to a navigation rail.
  static const double desktop = 900;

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
