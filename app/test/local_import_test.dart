import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:soundisle/core/local_import.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('soundisle_local_import_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('copies picked audio files and skips duplicates on retry', () async {
    final source = Directory(p.join(temp.path, 'source'))..createSync();
    final destination = p.join(temp.path, 'library');
    final song = File(p.join(source.path, 'Artist - Song.mp3'))
      ..writeAsBytesSync([1, 2, 3, 4]);
    final flac = File(p.join(source.path, 'Album - Track.flac'))
      ..writeAsBytesSync([5, 6, 7]);

    final first = await LocalAudioImport.copyFiles([
      XFile(song.path),
      XFile(flac.path),
    ], destinationDir: destination);

    expect(first.found, 2);
    expect(first.imported, 2);
    expect(first.skipped, 0);
    expect(first.failed, 0);
    expect(File(p.join(destination, 'Artist - Song.mp3')).readAsBytesSync(), [
      1,
      2,
      3,
      4,
    ]);
    expect(File(p.join(destination, 'Album - Track.flac')).readAsBytesSync(), [
      5,
      6,
      7,
    ]);

    final second = await LocalAudioImport.copyFiles([
      XFile(song.path),
      XFile(flac.path),
    ], destinationDir: destination);

    expect(second.imported, 0);
    expect(second.skipped, 2);
    expect(second.failed, 0);
    expect(Directory(destination).listSync().length, 2);
  });

  test('renames a same-name file with different content', () async {
    final firstSource = File(p.join(temp.path, 'first', 'song.mp3'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2]);
    final secondSource = File(p.join(temp.path, 'second', 'song.mp3'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    final destination = p.join(temp.path, 'library');

    final first = await LocalAudioImport.copyFiles([
      XFile(firstSource.path),
    ], destinationDir: destination);
    final second = await LocalAudioImport.copyFiles([
      XFile(secondSource.path),
    ], destinationDir: destination);

    expect(first.imported, 1);
    expect(second.imported, 1);
    expect(second.skipped, 0);
    expect(File(p.join(destination, 'song.mp3')).existsSync(), isTrue);
    expect(File(p.join(destination, 'song (1).mp3')).readAsBytesSync(), [
      1,
      2,
      3,
    ]);
  });

  test(
    'counts unsupported files as failed without stopping the batch',
    () async {
      final source = Directory(p.join(temp.path, 'source'))..createSync();
      final text = File(p.join(source.path, 'notes.txt'))
        ..writeAsStringSync('not audio');
      final song = File(p.join(source.path, 'ok.ogg'))
        ..writeAsBytesSync([9, 8, 7]);
      final destination = p.join(temp.path, 'library');

      final summary = await LocalAudioImport.copyFiles([
        XFile(text.path),
        XFile(song.path),
      ], destinationDir: destination);

      expect(summary.found, 2);
      expect(summary.imported, 1);
      expect(summary.failed, 1);
      expect(File(p.join(destination, 'ok.ogg')).existsSync(), isTrue);
      expect(File(p.join(destination, 'notes.txt')).existsSync(), isFalse);
    },
  );

  test(
    'returns null when picker is cancelled and imports when picked',
    () async {
      final destination = p.join(temp.path, 'library');
      expect(
        await LocalAudioImport.pick(
          destinationDir: destination,
          picker: () async => const [],
        ),
        isNull,
      );

      final song = File(p.join(temp.path, 'picked.m4a'))
        ..writeAsBytesSync([4, 4]);
      final summary = await LocalAudioImport.pick(
        destinationDir: destination,
        picker: () async => [XFile(song.path)],
      );
      expect(summary?.imported, 1);
      expect(summary?.message, '已导入 1 首');
    },
  );
}
