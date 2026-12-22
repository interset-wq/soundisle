part of 'player_controller.dart';

extension PlayerControllerLyrics on PlayerController {
  int get currentLyricIndex {
    if (lyrics.isEmpty) return -1;
    final pos = applyLyricOffset(position);
    var result = -1;
    for (var i = 0; i < lyrics.length; i++) {
      if (lyrics[i].time <= pos) {
        result = i;
      } else {
        break;
      }
    }
    return result;
  }

  /// Applies [lyricOffset] to a playback position for lyric highlighting.
  Duration applyLyricOffset(Duration position) =>
      position + Duration(milliseconds: (lyricOffset * 1000).round());
}

List<LyricLine> parseLrc(String raw) {
  final lines = <LyricLine>[];
  if (raw.trim().isEmpty) return lines;
  for (final line in raw.split('\n')) {
    // Only timestamps at the start of a line mark a new lyric line. Providers
    // that return word-synced LRC put a timestamp before every character; if
    // those were treated as line starts the same line would be repeated once
    // per character, which looks like the list is scrolling through copies of
    // the line. Leading timestamps (`[00:10.00][00:20.00]text`) still count,
    // because that is how a repeated chorus is written.
    final starts = <Match>[];
    var cursor = 0;
    while (true) {
      final match = lrcTagPattern.matchAsPrefix(line, cursor);
      if (match == null) break;
      starts.add(match);
      cursor = match.end;
      while (cursor < line.length &&
          (line[cursor] == ' ' || line[cursor] == '\t')) {
        cursor++;
      }
    }
    if (starts.isEmpty) continue;
    final text = cleanLyricText(line.replaceAll(lrcTagPattern, ''));
    if (text.isEmpty) continue;
    for (final match in starts) {
      final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
      final fractionRaw = match.group(3) ?? '0';
      final fraction = int.tryParse(fractionRaw) ?? 0;
      final ms = fractionRaw.length == 2
          ? fraction * 10
          : (fractionRaw.length == 1 ? fraction * 100 : fraction);
      lines.add(
        LyricLine(
          Duration(minutes: minutes, seconds: seconds, milliseconds: ms),
          text,
        ),
      );
    }
  }
  lines.sort((a, b) => a.time.compareTo(b.time));
  final deduped = <LyricLine>[];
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
