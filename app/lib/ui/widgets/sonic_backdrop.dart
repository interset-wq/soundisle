import 'package:flutter/material.dart';

/// Solid page backdrop behind app content.
///
/// Keeps the canvas calm and readable; shell chrome provides depth through its
/// own frosted surfaces instead of a decorative page gradient.
class SonicShoreBackground extends StatelessWidget {
  const SonicShoreBackground({
    super.key,
    required this.accent,
    required this.dark,
  });

  // Kept for API compatibility with theme/accent-aware call sites.
  final Color accent;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final base = dark ? const Color(0xFF070A12) : const Color(0xFFF4F6FC);
    return IgnorePointer(child: ColoredBox(color: base));
  }
}
