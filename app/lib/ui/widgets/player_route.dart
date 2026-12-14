import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../pages/player_page.dart';
import '../responsive.dart';
import '../shell_navigation.dart';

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

/// Opens a content page from the now-playing view while keeping the shell.
///
/// On wide windows the player is a view inside the shell, so follow-up pages
/// (artist/album search, the download centre) must land in the shell's content
/// navigator; otherwise they would cover the navigation rail, the docked queue
/// and the transport bar. Narrow layouts keep the full-screen stack, replacing
/// the player when [replace] is set so back still returns to the list.
Future<void> openContentFromPlayer(
  BuildContext context, {
  required bool inShell,
  required WidgetBuilder builder,
  bool replace = false,
}) {
  final route = MaterialPageRoute<void>(builder: builder);
  if (inShell) {
    final shell = ShellNavigation.maybeOf(context);
    if (shell?.navigator != null) {
      context.read<AppState>().setNowPlayingOpen(false);
      shell!.navigator!.push(route);
      return Future.value();
    }
  }
  if (replace) {
    return Navigator.of(context).pushReplacement(route);
  }
  return Navigator.of(context).push(route);
}
