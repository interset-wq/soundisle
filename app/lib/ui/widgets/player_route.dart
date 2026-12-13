import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../pages/player_page.dart';
import '../responsive.dart';

/// Opens the now-playing view.
///
/// Wide desktop windows keep the shell around it (navigation rail, docked
/// queue and the transport bar), so the page becomes a content view there,
/// like MusicPlayer2's main window. Narrow layouts slide a full-screen page
/// in from the bottom, which is what the phone UI expects.
Future<void> openPlayerPage(BuildContext context) {
  if (!context.mounted) return Future.value();
  final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop;
  if (wide) {
    context.read<AppState>().setNowPlayingOpen(true);
    return Future.value();
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder(
      opaque: false,
      pageBuilder: (_, _, _) => const PlayerPage(),
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
  );
}
