import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';

Map<String, dynamic> fileJson(
  String path, {
  int size = 1024,
  bool lossless = false,
  bool keep = false,
}) =>
    {
      'path': path,
      'fileName': path.split(r'\').last,
      'ext': '.flac',
      'size': size,
      'lossless': lossless,
      'keep': keep,
    };

void main() {
  test('duplicate group parses files and counts what a cleanup reclaims', () {
    final group = DuplicateGroup.fromJson({
      'key': 'a\u0000b',
      'artist': 'Aimer',
      'name': '残響散歌',
      'keepPath': r'D:\Music\a.flac',
      'files': [
        fileJson(r'D:\Music\a.flac', size: 30 << 20, lossless: true, keep: true),
        fileJson(r'D:\Music\a.mp3', size: 10 << 20),
        fileJson(r'D:\Music\a (1).mp3', size: 9 << 20),
      ],
    });

    expect(group.name, '残響散歌');
    expect(group.files.length, 3);
    expect(group.files.first.lossless, isTrue);
    expect(group.reclaimBytes, (19 << 20));
  });

  test('reclaim follows the chosen keep file, not the core default', () {
    final group = DuplicateGroup.fromJson({
      'key': 'k',
      'artist': 'X',
      'name': 'Y',
      'keepPath': r'D:\Music\Big.flac',
      'files': [
        fileJson(r'D:\Music\Big.flac', size: 40 << 20, keep: true),
        fileJson(r'D:\Music\Small.mp3', size: 4 << 20),
      ],
    });
    // The page recomputes with its own keep choice; the model exposes files so
    // swapping the kept copy is a client-side decision.
    expect(group.files.length, 2);
    expect(group.reclaimBytes, 4 << 20);
  });

  test('trash outcome flattens skipped entries into path: reason', () {
    final outcome = TrashOutcome.fromJson({
      'applied': true,
      'moved': [r'D:\Music\a.mp3.trash'],
      'skipped': [
        {'path': r'D:\Other\b.mp3', 'reason': '只能处理音乐目录内的文件'},
      ],
    });

    expect(outcome.applied, isTrue);
    expect(outcome.moved.single, endsWith('.trash'));
    expect(outcome.skipped.single, contains('只能处理音乐目录内的文件'));
  });

  test('missing optional fields degrade to empty values', () {
    final outcome = TrashOutcome.fromJson({'applied': false});
    expect(outcome.moved, isEmpty);
    expect(outcome.skipped, isEmpty);

    final group = DuplicateGroup.fromJson({'key': 'k'});
    expect(group.files, isEmpty);
    expect(group.reclaimBytes, 0);
  });
}