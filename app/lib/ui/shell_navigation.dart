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

/// Phone bottom-navigation order as indices into the shell pages:
/// 榜单 · 歌单 · 我的 · 设置 · 工具.
const List<int> phoneTabOrder = [0, 3, 1, 2, 4];

/// Bottom-bar slot that represents a shell page, clamped to the destinations
/// the phone bar actually renders (工具 is slot 4, not a fourth-tab fallback).
int phoneNavSlot(int pageIndex) {
  final slot = phoneTabOrder.indexOf(pageIndex);
  if (slot < 0) return 0;
  return slot.clamp(0, phoneTabOrder.length - 1);
}
