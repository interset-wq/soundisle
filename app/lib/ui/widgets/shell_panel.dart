import 'dart:ui' show ImageFilter;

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

/// Full-bleed frosted strip used by phone chrome (headers, dock and mini
/// player).
///
/// Unlike [ShellPanel], which floats as a rounded card over content, this
/// surface sits flush against the screen edge and lets the Sonic Shore backdrop
/// glow through a soft blur. That keeps the header and bottom chrome feeling
/// anchored to the page instead of pasted on top of it.
class GlassBar extends StatelessWidget {
  const GlassBar({
    super.key,
    this.child,
    this.border = const Border(),
    this.blurSigma = 22,
  });

  final Widget? child;
  final Border border;
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final base = theme.scaffoldBackgroundColor;
    // High-contrast mode swaps the blur for a near-solid strip so text on the
    // chrome never has to compete with moving content underneath.
    final highContrast = MediaQuery.highContrastOf(context);
    final blur = highContrast ? 0.0 : blurSigma;
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast ? base.withValues(alpha: 0.97) : null,
        gradient: highContrast
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  base.withValues(alpha: dark ? 0.78 : 0.76),
                  base.withValues(alpha: dark ? 0.66 : 0.62),
                ],
              ),
        border: border,
      ),
      child: child,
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
    final filtered = blur > 0
        ? BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: surface,
          )
        : surface;
    return ClipRect(
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          filtered,
          if (!highContrast && border.top.style != BorderStyle.none)
            edge(Alignment.topCenter),
          if (!highContrast && border.bottom.style != BorderStyle.none)
            edge(Alignment.bottomCenter),
        ],
      ),
    );
  }
}
