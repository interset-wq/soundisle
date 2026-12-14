import 'package:flutter/material.dart';

/// Gives pages rendered above the wide desktop shell (the docked now-playing
/// view) access to the shell's content navigator.
///
/// Pushing a route there keeps the navigation rail, the docked queue and the
/// transport bar visible, instead of covering the whole window with the root
/// navigator. Narrow layouts do not install this scope; they keep the
/// full-screen page stack the phone UI expects.
class ShellNavigation extends InheritedWidget {
  const ShellNavigation({
    super.key,
    required this.navigatorKey,
    required super.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  NavigatorState? get navigator => navigatorKey.currentState;

  static ShellNavigation? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ShellNavigation>();

  @override
  bool updateShouldNotify(ShellNavigation oldWidget) =>
      navigatorKey != oldWidget.navigatorKey;
}
