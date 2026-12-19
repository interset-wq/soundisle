import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    required this.url,
    this.size = 56,
    this.radius = 12,
    this.seed = '',
    this.icon = Icons.music_note_rounded,
    this.fill = false,
  });

  final String url;
  final double size;
  final double radius;
  final String seed;
  final IconData icon;

  /// Fill the incoming constraints instead of a [size] box, for banner covers.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final size = this.size;
    final box = url.isEmpty
        ? _fallback(context)
        : CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.cover,
            fadeInDuration: const Duration(milliseconds: 240),
            fadeOutDuration: const Duration(milliseconds: 120),
            placeholder: (_, _) => const _CoverShimmer(),
            errorWidget: (_, _, _) => _fallback(context),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: fill ? SizedBox.expand(child: box) : SizedBox(width: size, height: size, child: box),
    );
  }

  Widget _fallback(BuildContext context) {
    final colors = _palette(seed);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        // fill 模式下 size 可能是非有限值（由调用方布局决定），回退到固定尺寸。
        child: Icon(icon, size: size.isFinite ? size * 0.36 : 32, color: Colors.white.withValues(alpha: 0.82)),
      ),
    );
  }

  List<Color> _palette(String value) {
    const palettes = [
      [Color(0xFF6A5AE0), Color(0xFFB06AB3)],
      [Color(0xFF1F6FEB), Color(0xFF20C4C9)],
      [Color(0xFFE85D75), Color(0xFFFFA26B)],
      [Color(0xFF00B09B), Color(0xFF96C93D)],
      [Color(0xFF8E2DE2), Color(0xFF4A00E0)],
      [Color(0xFFF857A6), Color(0xFFFF5858)],
    ];
    final hash = value.isEmpty ? 0 : value.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff);
    return palettes[hash % palettes.length];
  }
}

/// 加载占位：中性灰底上一道流光周期性扫过，不随封面变色，
/// 和网易云/QQ音乐的封面骨架屏一致。
class _CoverShimmer extends StatefulWidget {
  const _CoverShimmer();

  @override
  State<_CoverShimmer> createState() => _CoverShimmerState();
}

class _CoverShimmerState extends State<_CoverShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05);
    final sheen = dark ? Colors.white.withValues(alpha: 0.09) : Colors.white.withValues(alpha: 0.55);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_controller.value);
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(decoration: BoxDecoration(color: base)),
              Align(
                alignment: Alignment(-3 + t * 6, 0),
                child: FractionallySizedBox(
                  widthFactor: 0.45,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          sheen.withValues(alpha: 0),
                          sheen,
                          sheen.withValues(alpha: 0),
                        ],
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
