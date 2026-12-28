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

/// Full-bleed chrome strip used by phone headers, dock and mini player.
///
/// Unlike [ShellPanel], which floats as a rounded card over content, this
/// surface sits flush against the screen edge. It uses a solid canvas-tinted
/// fill so scrolled content never shows through behind titles or controls.
class GlassBar extends StatelessWidget {
  const GlassBar({
    super.key,
    this.child,
    this.border = const Border(),
    this.blurSigma = 22,
  });

  final Widget? child;
  final Border border;
  // Kept for API compatibility; the strip is intentionally solid now.
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final base = theme.scaffoldBackgroundColor;
    final highContrast = MediaQuery.highContrastOf(context);
    final fill = highContrast
        ? base
        : Color.alphaBlend(
            (dark ? Colors.white : Colors.black).withValues(
              alpha: dark ? 0.035 : 0.02,
            ),
            base,
          );
    final edgeColor = Colors.white.withValues(alpha: dark ? 0.10 : 0.65);
    Widget edge(Alignment alignment) => Positioned.fill(
      child: Align(
        alignment: alignment,
        child: IgnorePointer(
          child: SizedBox(
            height: 1,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.transparent, edgeColor, Colors.transparent],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return ClipRect(
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: fill, border: border),
            child: child,
          ),
          if (!highContrast && border.top.style != BorderStyle.none)
            edge(Alignment.topCenter),
          if (!highContrast && border.bottom.style != BorderStyle.none)
            edge(Alignment.bottomCenter),
        ],
      ),
    );
  }
}
