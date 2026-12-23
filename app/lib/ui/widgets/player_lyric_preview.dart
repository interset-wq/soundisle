import 'package:flutter/material.dart';

import '../../core/player_controller.dart';
import '../theme.dart';
import 'lyric_word_text.dart';

/// A two-line lyric preview under the song title on the phone player.
///
/// It is the player's most personal piece of content: the current line fills
/// word by word in the accent colour, the next line stays quiet underneath,
/// and tapping anywhere on it opens the full lyrics stage.
class PlayerLyricPreview extends StatelessWidget {
  const PlayerLyricPreview({
    super.key,
    required this.player,
    required this.onTap,
    this.compact = false,
  });

  final PlayerController player;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final lyrics = player.lyrics;
    if (lyrics.isEmpty) return const SizedBox.shrink();
    return StreamBuilder<Duration>(
      stream: player.player.positionStream,
      builder: (context, snapshot) {
        final index = player.currentLyricIndex;
        final activeIndex = index < 0 ? 0 : index.clamp(0, lyrics.length - 1);
        final active = lyrics[activeIndex];
        final nextIndex = activeIndex + 1;
        final next = index >= 0 && nextIndex < lyrics.length
            ? lyrics[nextIndex]
            : null;
        final position = player.applyLyricOffset(
          snapshot.data ?? player.position,
        );
        final accent = AppColors.accent;
        final onSurface = Theme.of(context).colorScheme.onSurface;
        final activeColor = index < 0
            ? context.neutral(0.52)
            : Color.lerp(onSurface, accent, 0.62)!;
        final dim = context.neutral(0.30);
        final hasWords =
            activeIndex < player.wordLyrics.length &&
            player.wordLyrics[activeIndex].hasWordTiming;
        final activeText = hasWords
            ? LyricWordText(
                line: player.wordLyrics[activeIndex],
                position: position,
                style: TextStyle(
                  fontSize: compact ? 15.5 : 17,
                  height: 1.34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                ),
                dimColor: dim,
                activeColor: activeColor,
                textAlign: TextAlign.start,
                maxLines: 2,
              )
            : Text(
                active.text.trim().isEmpty ? '…' : active.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 15.5 : 17,
                  height: 1.34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                  color: activeColor,
                ),
              );
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    activeText,
                    if (!compact && next != null && next.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          next.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            fontWeight: FontWeight.w500,
                            color: context.neutral(0.38),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
