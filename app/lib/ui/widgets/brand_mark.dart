import 'package:flutter/material.dart';

/// The app logo, shared by the launcher icon, the splash screen and the
/// in-app headers so the branding stays consistent everywhere.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40, this.radius});

  final double size;

  /// Defaults to the same corner ratio as the launcher icon.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius ?? size * 0.26),
      child: Image.asset(
        'assets/branding/app_icon_512.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}
