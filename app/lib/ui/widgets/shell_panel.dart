import 'package:flutter/material.dart';

import '../theme.dart';

/// Rounded, bordered Ink Glass panel used by persistent shell chrome.
///
/// Header, sidebar, queue dock, transport deck and floating mini player all go
/// through this widget so every piece of the shell carries the same fill,
/// 1px border, corner radius and soft shadow as the refreshed pages.
class ShellPanel extends StatelessWidget {
  const ShellPanel({
    super.key,
    this.radius = AppRadius.lg,
    this.padding,
    required this.child,
  });

  final double radius;
  final EdgeInsetsGeometry? padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    return DecoratedBox(
      decoration: context.shellPanelDecoration(radius: radius),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: content,
      ),
    );
  }
}
