import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A tappable surface that also supports swipe-to-skip, so call sites can keep
/// the same widget tree they used with [InkWell] and only swap the constructor.
class SwipeInkWell extends StatelessWidget {
  const SwipeInkWell({
    super.key,
    required this.onTap,
    required this.onNext,
    required this.onPrevious,
    this.onSwipeUp,
    required this.child,
  });

  final VoidCallback onTap;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback? onSwipeUp;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SwipeToSkip(
      onNext: onNext,
      onPrevious: onPrevious,
      onSwipeUp: onSwipeUp,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        child: child,
      ),
    );
  }
}

/// Horizontal swipe gesture for "previous / next track", used by the mini
/// player and the player page. The content follows the finger a little and
/// springs back; a short swipe with enough velocity also counts.
class SwipeToSkip extends StatefulWidget {
  const SwipeToSkip({
    super.key,
    required this.child,
    required this.onNext,
    required this.onPrevious,
    this.onSwipeUp,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  /// Swipe up, used to expand the mini player into the full player page.
  final VoidCallback? onSwipeUp;
  final bool enabled;

  @override
  State<SwipeToSkip> createState() => _SwipeToSkipState();
}

class _SwipeToSkipState extends State<SwipeToSkip> {
  static const _threshold = 56.0;
  static const _velocity = 640.0;
  static const _maxOffset = 120.0;

  double _offset = 0;
  bool _settling = false;

  void _onUpdate(DragUpdateDetails details) {
    setState(() {
      _settling = false;
      _offset = (_offset + details.delta.dx).clamp(-_maxOffset, _maxOffset);
    });
  }

  void _onEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final next = _offset <= -_threshold || velocity <= -_velocity;
    final previous = _offset >= _threshold || velocity >= _velocity;
    setState(() {
      _offset = 0;
      _settling = true;
    });
    if (!next && !previous) return;
    HapticFeedback.selectionClick();
    if (next) {
      widget.onNext();
    } else {
      widget.onPrevious();
    }
  }

  /// Vertical drag only exists on the mini player, so it stays a separate
  /// recognizer: horizontal wins for track skips, vertical wins for "expand",
  /// and a diagonal drag resolves to whichever axis moved first.
  void _onVerticalEnd(DragEndDetails details) {
    final dy = details.primaryVelocity ?? 0;
    if (dy <= -160) widget.onSwipeUp?.call();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: widget.enabled ? _onUpdate : null,
      onHorizontalDragEnd: widget.enabled ? _onEnd : null,
      onVerticalDragEnd:
          widget.enabled && widget.onSwipeUp != null ? _onVerticalEnd : null,
      child: AnimatedContainer(
        duration: _settling ? const Duration(milliseconds: 180) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(_offset, 0, 0),
        child: widget.child,
      ),
    );
  }
}
