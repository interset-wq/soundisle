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
    required this.child,
  });

  final VoidCallback onTap;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SwipeToSkip(
      onNext: onNext,
      onPrevious: onPrevious,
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
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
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

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: widget.enabled ? _onUpdate : null,
      onHorizontalDragEnd: widget.enabled ? _onEnd : null,
      child: AnimatedContainer(
        duration: _settling ? const Duration(milliseconds: 180) : Duration.zero,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(_offset, 0, 0),
        child: widget.child,
      ),
    );
  }
}
