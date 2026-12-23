import 'package:flutter/material.dart';

import '../../core/word_lyric.dart';

/// One lyric line with smooth word-by-word karaoke fill.
///
/// The parser only stores each word's start, so the last word fills over a
/// short 520 ms window (or up to the next word, whichever is shorter) instead
/// of jumping to full colour. This is shared by the phone cover preview and
/// the full-screen lyrics stage.
class LyricWordText extends StatelessWidget {
  const LyricWordText({
    super.key,
    required this.line,
    required this.position,
    required this.style,
    required this.dimColor,
    required this.activeColor,
    this.textAlign = TextAlign.center,
    this.maxLines = 2,
  });

  final WordLyricLine line;
  final Duration position;
  final TextStyle style;
  final Color dimColor;
  final Color activeColor;
  final TextAlign textAlign;
  final int maxLines;

  Color _wordColor(int index) {
    final words = line.words;
    final start = words[index].start;
    if (position <= start) return dimColor;
    final next = index + 1 < words.length ? words[index + 1].start : null;
    var end = start + const Duration(milliseconds: 520);
    if (next != null && next > start) {
      final gap = next - start;
      if (gap < const Duration(milliseconds: 1200)) end = next;
    }
    final span = end - start;
    if (span <= Duration.zero) return activeColor;
    final fraction = ((position - start).inMicroseconds / span.inMicroseconds)
        .clamp(0.0, 1.0);
    return Color.lerp(
      dimColor,
      activeColor,
      Curves.easeOut.transform(fraction),
    )!;
  }

  @override
  Widget build(BuildContext context) {
    if (line.words.isEmpty) {
      return Text(
        line.text,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(color: activeColor),
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < line.words.length; i++)
            TextSpan(
              text: line.words[i].text,
              style: TextStyle(color: _wordColor(i)),
            ),
        ],
      ),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
