import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'common.dart';

/// Gold used for stars. Kept out of [AppColors] on purpose: it is a rating
/// convention shared with every other player, not part of the accent system, so
/// it must not follow the cover-derived accent.
const Color kStarColor = Color(0xFFF3C24B);

/// Five stars for one song. Read-only by default; pass [onChanged] (or use
/// [SongStarRating], which talks to [AppState]) to make it interactive.
///
/// Hovering previews the value the click would set, which is what makes a
/// 12px star row usable without a tooltip.
class StarRating extends StatefulWidget {
  const StarRating({
    super.key,
    required this.value,
    this.onChanged,
    this.size = 14,
    this.spacing = 0,
  });

  final int value;
  final ValueChanged<int>? onChanged;
  final double size;
  final double spacing;

  @override
  State<StarRating> createState() => _StarRatingState();
}

class _StarRatingState extends State<StarRating> {
  int _hovered = -1;

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onChanged != null;
    final shown = _hovered >= 0 ? _hovered : widget.value;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var star = 1; star <= 5; star++)
          MouseRegion(
            cursor: interactive
                ? SystemMouseCursors.click
                : MouseCursor.defer,
            onEnter: interactive ? (_) => setState(() => _hovered = star) : null,
            onExit: interactive ? (_) => setState(() => _hovered = -1) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: interactive
                  // Tapping the current value clears it, so one star is not a
                  // one-way door.
                  ? () => widget.onChanged!(
                      widget.value == star ? 0 : star,
                    )
                  : null,
              child: Padding(
                padding: EdgeInsets.only(right: widget.spacing),
                child: Icon(
                  star <= shown
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  size: widget.size,
                  color: star <= shown
                      ? (_hovered >= 0 ? kStarColor.withValues(alpha: 0.75) : kStarColor)
                      : context.neutral(0.22),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// [StarRating] bound to one song's stored rating.
class SongStarRating extends StatelessWidget {
  const SongStarRating({super.key, required this.song, this.size = 14});

  final Song song;
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return StarRating(
      value: app.ratingOf(song),
      size: size,
      onChanged: (stars) => app.setRating(song, stars),
    );
  }
}

/// The rating cell of the desktop song table. Always shows five stars rather
/// than a placeholder, because the column doubles as the fastest way to rate a
/// song: unrated rows keep outline stars and one click fills them.
class SongRatingCell extends StatelessWidget {
  const SongRatingCell({super.key, required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return StarRating(
      value: app.ratingOf(song),
      size: 12,
      spacing: 1,
      onChanged: (stars) => app.setRating(song, stars),
    );
  }
}

/// Rating row for the song action sheet: five tappable stars plus the label.
class SongRatingTile extends StatelessWidget {
  const SongRatingTile({super.key, required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final value = app.ratingOf(song);
    return ListTile(
      leading: Icon(
        value > 0 ? Icons.star_rounded : Icons.star_outline_rounded,
        color: value > 0 ? kStarColor : null,
      ),
      title: const Text('评分'),
      subtitle: value == 0
          ? const Text(
              '还没评过分',
              style: TextStyle(fontSize: 11),
            )
          : Text(
              '$value 星',
              style: const TextStyle(fontSize: 11),
            ),
      trailing: StarRating(
        value: value,
        size: 20,
        spacing: 2,
        onChanged: (stars) => app.setRating(song, stars),
      ),
      onTap: () => showAppSnack(context, '点右边的星星评分'),
    );
  }
}