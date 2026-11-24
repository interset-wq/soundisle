// Word-level LRC parsing for the karaoke lyric view.
//
// Providers such as netease return word-synced lyrics where every character
// or word carries its own timestamp: `[00:13.01]从[00:13.67]不…`. Line-level
// parsers flatten that into a plain line; this module keeps the per-word
// start times so the UI can highlight words as the song progresses.

/// One LRC timestamp such as `[01:23.45]`, `[01:23:45]` or `[01:23]`.
final lrcTagPattern =
    RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');

/// Decodes a [lrcTagPattern] match into a [Duration]. The fractional part is
/// tenths when two digits (LRC standard) but some providers emit one or three.
Duration lrcTagTime(Match match) {
  final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
  final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
  final fractionRaw = match.group(3) ?? '0';
  final fraction = int.tryParse(fractionRaw) ?? 0;
  final ms = fractionRaw.length == 2
      ? fraction * 10
      : (fractionRaw.length == 1 ? fraction * 100 : fraction);
  return Duration(minutes: minutes, seconds: seconds, milliseconds: ms);
}

/// Removes the spaces word-synced lyrics insert between every character.
///
/// Some providers (netease among them) return `[00:13.01]从[00:13.67]不…`
/// where each character carries its own timestamp and token boundaries are
/// padded with spaces. Those spaces are not part of the lyric.
String cleanLyricText(String text) {
  var cleaned = text.trim();
  cleaned = cleaned.replaceAllMapped(
    RegExp(
      r'(?<=[\u3040-\u30ff\u3400-\u9fff])\s+(?=[\u3040-\u30ff\u3400-\u9fff])',
    ),
    (_) => '',
  );
  return cleaned;
}

/// One piece of a word-synced lyric line with its own start time.
class WordToken {
  const WordToken(this.text, this.start);

  final String text;
  final Duration start;
}

/// A lyric line plus, when available, per-word start times.
class WordLyricLine {
  const WordLyricLine({
    required this.time,
    required this.text,
    required this.words,
  });

  final Duration time;

  /// Plain text of the line. For word-synced lines this is the words joined
  /// together and may differ slightly in spacing from the line-level parser;
  /// the UI renders [words] instead when [hasWordTiming] is true.
  final String text;

  final List<WordToken> words;

  /// True when individual words carry their own timestamps (karaoke-capable).
  bool get hasWordTiming => words.length > 1;
}

/// Parses raw LRC into lines with word-level timing where the provider gives
/// it. Lines produce the same (time, count) sequence as the line-level parser
/// — one entry per leading timestamp — so indices stay aligned.
List<WordLyricLine> parseWordLrc(String raw) {
  final lines = <WordLyricLine>[];
  if (raw.trim().isEmpty) return lines;
  for (final physical in raw.split('\n')) {
    // Consecutive timestamps at the start of the line mark (possibly
    // repeated) occurrences of this line; timestamps later in the line start
    // a word.
    final starts = <Match>[];
    var cursor = 0;
    while (true) {
      final match = lrcTagPattern.matchAsPrefix(physical, cursor);
      if (match == null) break;
      starts.add(match);
      cursor = match.end;
      while (cursor < physical.length &&
          (physical[cursor] == ' ' || physical[cursor] == '\t')) {
        cursor++;
      }
    }
    if (starts.isEmpty) continue;
    final body = physical.substring(cursor);
    if (body.trim().isEmpty) continue;

    // Split the body at embedded tags; each chunk is a word starting at the
    // tag that precedes it (the first chunk starts at the first line tag).
    final base = lrcTagTime(starts.first);
    final tokenTexts = <String>[];
    final tokenOffsets = <int>[];
    var current = base;
    var textStart = 0;
    for (final m in lrcTagPattern.allMatches(body)) {
      final chunk = body.substring(textStart, m.start).trim();
      if (chunk.isNotEmpty) {
        tokenTexts.add(chunk);
        tokenOffsets.add(current.inMilliseconds - base.inMilliseconds);
      }
      current = lrcTagTime(m);
      textStart = m.end;
    }
    final tail = body.substring(textStart).trim();
    if (tail.isNotEmpty) {
      tokenTexts.add(tail);
      tokenOffsets.add(current.inMilliseconds - base.inMilliseconds);
    }
    if (tokenTexts.isEmpty) continue;

    for (final start in starts) {
      final shift = lrcTagTime(start).inMilliseconds - base.inMilliseconds;
      lines.add(
        WordLyricLine(
          time: lrcTagTime(start),
          text: cleanLyricText(tokenTexts.join('')),
          words: [
            for (var k = 0; k < tokenTexts.length; k++)
              WordToken(
                cleanLyricText(tokenTexts[k]),
                Duration(
                  milliseconds:
                      base.inMilliseconds + tokenOffsets[k] + shift,
                ),
              ),
          ],
        ),
      );
    }
  }
  lines.sort((a, b) => a.time.compareTo(b.time));
  final deduped = <WordLyricLine>[];
  for (final line in lines) {
    if (deduped.isNotEmpty &&
        deduped.last.time == line.time &&
        deduped.last.text == line.text) {
      continue;
    }
    deduped.add(line);
  }
  return deduped;
}
