import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'cover_art.dart';

/// Signature Soundisle artwork: a slowly drifting island cut from the cover
/// while playing, settling into a rounded tile when paused.
///
/// The image itself never rotates; only the clipping contour turns, so the
/// artwork stays readable just like the reference player designs. Rotation is
/// skipped entirely when the platform asks for reduced motion.
class IslandArtwork extends StatefulWidget {
  const IslandArtwork({
    super.key,
    required this.url,
    required this.size,
    required this.seed,
    required this.playing,
  });

  final String url;
  final double size;
  final String seed;
  final bool playing;

  @override
  State<IslandArtwork> createState() => _IslandArtworkState();
}

class _IslandArtworkState extends State<IslandArtwork>
    with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 40),
  );
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.playing ? 1 : 0,
  );
  bool _reduceMotion = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    final changed = reduce != _reduceMotion;
    _reduceMotion = reduce;
    if (!_initialized || changed) {
      _initialized = true;
      _sync(instant: true);
    }
  }

  @override
  void didUpdateWidget(covariant IslandArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) _sync();
  }

  void _sync({bool instant = false}) {
    final target = widget.playing ? 1.0 : 0.0;
    if (widget.playing && !_reduceMotion) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
    if (instant || _reduceMotion) {
      _morph.value = target;
    } else if ((_morph.value - target).abs() > 0.001) {
      _morph.animateTo(target, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppColors.accent;
    final accentAlt = AppColors.accentAlt;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_spin, _morph]),
        builder: (context, _) {
          final path = islandArtworkPath(
            Size.square(widget.size),
            angle: _spin.value * math.pi * 2,
            morph: _morph.value,
            seed: widget.seed,
          );
          return SizedBox(
            width: widget.size,
            height: widget.size,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  painter: _HaloPainter(
                    path: path,
                    size: widget.size,
                    accent: accent,
                    accentAlt: accentAlt,
                    dark: dark,
                  ),
                ),
                ClipPath(
                  clipper: _IslandClipper(path),
                  child: CoverArt(
                    url: widget.url,
                    size: widget.size,
                    radius: 0,
                    seed: widget.seed,
                  ),
                ),
                IgnorePointer(
                  child: CustomPaint(
                    painter: _RimPainter(path: path, dark: dark),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Builds the closed island contour at [angle] radians, morphing from a
/// rounded square at `morph = 0` to an organic blob at `morph = 1`.
Path islandArtworkPath(
  Size size, {
  required double angle,
  required double morph,
  String seed = '',
}) {
  final hash = seed.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff);
  final phase1 = (hash % 360) * math.pi / 180;
  final phase2 = ((hash ~/ 7) % 360) * math.pi / 180;
  final phase3 = ((hash ~/ 13) % 360) * math.pi / 180;
  final radius = size.shortestSide * 0.435;
  const steps = 120;
  // Superellipse exponent 2/n with n = 4.2 gives a softly rounded square.
  final square = 2.0 / 4.2;
  final points = <Offset>[];
  for (var i = 0; i < steps; i++) {
    final theta = i / steps * math.pi * 2;
    final blobRadius =
        1 +
        0.060 * math.sin(3 * theta + phase1) +
        0.034 * math.cos(5 * theta + phase2) +
        0.020 * math.sin(2 * theta + phase3);
    final spin = theta + angle;
    final blobX = math.cos(spin) * radius * blobRadius;
    final blobY = math.sin(spin) * radius * blobRadius;
    final c = math.cos(theta);
    final s = math.sin(theta);
    final squareX =
        (c < 0 ? -1 : 1) * math.pow(c.abs(), square) * radius * 0.94;
    final squareY =
        (s < 0 ? -1 : 1) * math.pow(s.abs(), square) * radius * 0.94;
    final x = squareX + (blobX - squareX) * morph;
    final y = squareY + (blobY - squareY) * morph;
    points.add(Offset(size.width / 2 + x, size.height / 2 + y));
  }
  final path = Path();
  final start = (points.last + points.first) / 2;
  path.moveTo(start.dx, start.dy);
  for (var i = 0; i < points.length; i++) {
    final point = points[i];
    final next = points[(i + 1) % points.length];
    final mid = (point + next) / 2;
    path.quadraticBezierTo(point.dx, point.dy, mid.dx, mid.dy);
  }
  path.close();
  return path;
}

class _IslandClipper extends CustomClipper<Path> {
  const _IslandClipper(this.path);

  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(covariant _IslandClipper oldClipper) =>
      oldClipper.path != path;
}

class _HaloPainter extends CustomPainter {
  const _HaloPainter({
    required this.path,
    required this.size,
    required this.accent,
    required this.accentAlt,
    required this.dark,
  });

  final Path path;
  final double size;
  final Color accent;
  final Color accentAlt;
  final bool dark;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final glow = Paint()
      ..style = PaintingStyle.fill
      ..color = accent.withValues(alpha: dark ? 0.34 : 0.24)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, size * 0.075);
    canvas.drawPath(path.shift(Offset(0, size * 0.025)), glow);
    final secondary = Paint()
      ..style = PaintingStyle.fill
      ..color = accentAlt.withValues(alpha: dark ? 0.20 : 0.16)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, size * 0.095);
    canvas.drawPath(path.shift(Offset(-size * 0.035, size * 0.015)), secondary);
  }

  @override
  bool shouldRepaint(covariant _HaloPainter oldDelegate) =>
      oldDelegate.path != path ||
      oldDelegate.accent != accent ||
      oldDelegate.accentAlt != accentAlt ||
      oldDelegate.dark != dark;
}

class _RimPainter extends CustomPainter {
  const _RimPainter({required this.path, required this.dark});

  final Path path;
  final bool dark;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final rect = Offset.zero & canvasSize;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: dark ? 0.32 : 0.82),
          Colors.white.withValues(alpha: dark ? 0.04 : 0.12),
          AppColors.accent.withValues(alpha: dark ? 0.22 : 0.18),
        ],
      ).createShader(rect);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _RimPainter oldDelegate) =>
      oldDelegate.path != path || oldDelegate.dark != dark;
}
