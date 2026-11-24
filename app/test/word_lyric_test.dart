import 'package:flutter_test/flutter_test.dart';

import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/core/word_lyric.dart';

const wordSynced = '''
[ar:测试歌手]
[ti:测试歌曲]
[00:01.00]作词：测试
[00:03.01]从[00:03.67]不[00:03.94]知
[00:04.00]La [00:04.30]la [00:04.60]la
[00:10.00][00:20.00]重复的 chorus
''';

void main() {
  test('plain line produces a single word without timing', () {
    final lines = parseWordLrc('[00:01.00]作词：测试');
    expect(lines, hasLength(1));
    expect(lines[0].words, hasLength(1));
    expect(lines[0].words.single.text, '作词：测试');
    expect(lines[0].words.single.start, const Duration(milliseconds: 1000));
    expect(lines[0].hasWordTiming, isFalse);
  });

  test('word-synced line keeps per-word start times', () {
    final lines = parseWordLrc(wordSynced);
    final line = lines.singleWhere((l) => l.text == '从不知');
    expect(line.hasWordTiming, isTrue);
    expect(
      line.words.map((w) => w.text).toList(),
      ['从', '不', '知'],
    );
    expect(
      line.words.map((w) => w.start.inMilliseconds).toList(),
      [3010, 3670, 3940],
    );
  });

  test('latin words keep their own tokens', () {
    final lines = parseWordLrc(wordSynced);
    final line = lines.singleWhere((l) => l.time == const Duration(milliseconds: 4000));
    expect(line.hasWordTiming, isTrue);
    expect(
      line.words.map((w) => '${w.text}@${w.start.inMilliseconds}').toList(),
      ['La@4000', 'la@4300', 'la@4600'],
    );
  });

  test('repeated chorus produces one line per leading tag', () {
    final lines = parseWordLrc(wordSynced);
    final chorus = lines
        .where((l) => l.text == '重复的 chorus')
        .toList();
    expect(chorus, hasLength(2));
    expect(chorus[0].time, const Duration(seconds: 10));
    expect(chorus[1].time, const Duration(seconds: 20));
    expect(chorus[0].words.single.start, const Duration(seconds: 10));
    expect(chorus[1].words.single.start, const Duration(seconds: 20));
    expect(chorus.every((l) => !l.hasWordTiming), isTrue);
  });

  test('metadata lines without timestamps are skipped', () {
    final lines = parseWordLrc(wordSynced);
    expect(lines, hasLength(5));
  });

  test('line count and times stay aligned with parseLrc', () {
    final plain = parseLrc(wordSynced);
    final words = parseWordLrc(wordSynced);
    expect(words.length, plain.length);
    for (var i = 0; i < plain.length; i++) {
      expect(words[i].time, plain[i].time, reason: 'line $i');
    }
  });

  test('fractional seconds support one and three digits', () {
    final a = lrcTagTime(
      lrcTagPattern.firstMatch('[00:01.1]')!,
    );
    final b = lrcTagTime(
      lrcTagPattern.firstMatch('[00:01.123]')!,
    );
    expect(a, const Duration(milliseconds: 1100));
    expect(b, const Duration(milliseconds: 1123));
  });

  test('empty input yields no lines', () {
    expect(parseWordLrc(''), isEmpty);
    expect(parseWordLrc('[ar:x]\n[ti:y]'), isEmpty);
  });
}
