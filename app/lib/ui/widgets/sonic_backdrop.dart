import 'package:flutter/material.dart';

import '../theme.dart';

/// Ambient "sonic shore" backdrop: soft accent-tinted glows behind a screen.
///
/// This gives Soundisle its own atmosphere (ink + aurora tide) without fighting
/// content. It is deliberately cheap (no animation, a few gradients) and reacts
/// to the active accent, including cover-derived colors.
class SonicShoreBackground extends StatelessWidget {
  const SonicShoreBackground({
    super.key,
    required this.accent,
    required this.dark,
  });

  final Color accent;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final base = dark ? const Color(0xFF070A12) : const Color(0xFFF4F6FC);
    final glowA = accent.withValues(alpha: dark ? 0.22 : 0.14);
    final glowB = AppColors.accentAlt.withValues(alpha: dark ? 0.16 : 0.10);
    final glowC = accent.withValues(alpha: dark ? 0.10 : 0.07);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: base),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Top-left aurora bloom.
            Align(
              alignment: const Alignment(-1.15, -1.1),
              child: Container(
                width: 520,
                height: 520,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowA, glowA.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // Right-side tide glow.
            Align(
              alignment: const Alignment(1.1, -0.2),
              child: Container(
                width: 420,
                height: 420,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowB, glowB.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // Lower warm echo to keep the stage from feeling flat.
            Align(
              alignment: const Alignment(-0.2, 1.15),
              child: Container(
                width: 520,
                height: 360,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowC, glowC.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // A faint vertical sheen so glass panels have something to catch.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.03 : 0.35),
                    Colors.transparent,
                    dark
                        ? Colors.black.withValues(alpha: 0.12)
                        : Colors.transparent,
                  ],
                  stops: const [0.0, 0.42, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
