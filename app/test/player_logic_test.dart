import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';

Song testSong(String id) => Song(
  id: id,
  name: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  duration: 200,
  source: 'netease',
);

void main() {
  group('playback snapshot', () {
    test('round-trips queue, position and playback modes', () {
      final snapshot = PlaybackSnapshot(
        songs: [testSong('1'), testSong('2')],
        index: 1,
        position: const Duration(minutes: 1, seconds: 23),
        shuffle: true,
        repeat: PlaybackRepeatMode.one,
        speed: 1.5,
      );
      final restored = decodePlaybackSnapshot(
        jsonEncode(encodePlaybackSnapshot(snapshot)),
      );
      expect(restored, isNotNull);
      expect(restored!.songs.map((e) => e.key), hasLength(2));
      expect(restored.index, 1);
      expect(restored.position, const Duration(minutes: 1, seconds: 23));
      expect(restored.shuffle, isTrue);
      expect(restored.repeat, PlaybackRepeatMode.one);
      expect(restored.speed, 1.5);
    });

    test('ignores corrupt or outdated data', () {
      expect(decodePlaybackSnapshot(null), isNull);
      expect(decodePlaybackSnapshot(''), isNull);
      expect(decodePlaybackSnapshot('not json'), isNull);
      expect(decodePlaybackSnapshot('{"v": 99, "songs": []}'), isNull);
      expect(decodePlaybackSnapshot('{"v": 1, "songs": []}'), isNull);
    });

    test('clamps a stale index into range', () {
      final restored = decodePlaybackSnapshot(
        jsonEncode({
          'v': playbackSnapshotVersion,
          'songs': [testSong('1').toJson()],
          'index': 9,
          'positionMs': 0,
          'shuffle': false,
          'repeat': 'off',
          'speed': 1.0,
        }),
      );
      expect(restored, isNotNull);
      expect(restored!.index, 0);
    });
  });

  group('directPlaybackUri', () {
    test('keeps file and http URLs out of provider resolution', () {
      final file = Song(
        id: 'file:///music/a.mp3',
        name: 'a',
        artist: '',
        source: 'file',
        url: 'file:///music/a.mp3',
      );
      expect(directPlaybackUri(file), Uri.parse('file:///music/a.mp3'));

      final remote = Song(
        id: 'https://example.com/a.mp3',
        name: 'a',
        artist: '',
        source: 'https',
        url: 'https://example.com/a.mp3',
      );
      expect(directPlaybackUri(remote), Uri.parse('https://example.com/a.mp3'));
    });

    test('leaves provider and local-library songs alone', () {
      expect(directPlaybackUri(testSong('1')), isNull);
      expect(
        directPlaybackUri(
          Song(
            id: 'local:/music/a.mp3',
            name: 'a',
            artist: '',
            source: 'local',
            url: '/api/v1/library/stream?path=%2Fmusic%2Fa.mp3',
          ),
        ),
        isNull,
      );
    });
  });

  group('playbackEndAction', () {
    test('sleep timer wins over repeat-one', () {
      expect(
        playbackEndAction(
          sleepAfterCurrent: true,
          repeat: PlaybackRepeatMode.one,
          hasNext: true,
        ),
        PlaybackEndAction.pauseAtStart,
      );
    });

    test('repeat-one replays even on the last track', () {
      expect(
        playbackEndAction(
          sleepAfterCurrent: false,
          repeat: PlaybackRepeatMode.one,
          hasNext: false,
        ),
        PlaybackEndAction.replay,
      );
    });

    test('repeat-all advances and wraps on the last track', () {
      expect(
        playbackEndAction(
          sleepAfterCurrent: false,
          repeat: PlaybackRepeatMode.all,
          hasNext: false,
        ),
        PlaybackEndAction.advance,
      );
    });

    test('repeat-off advances while tracks remain', () {
      expect(
        playbackEndAction(
          sleepAfterCurrent: false,
          repeat: PlaybackRepeatMode.off,
          hasNext: true,
        ),
        PlaybackEndAction.advance,
      );
    });

    test('repeat-off pauses at the end of the queue', () {
      expect(
        playbackEndAction(
          sleepAfterCurrent: false,
          repeat: PlaybackRepeatMode.off,
          hasNext: false,
        ),
        PlaybackEndAction.pauseAtStart,
      );
    });
  });

  group('engineIdleAction', () {
    EngineIdleAction decide({
      bool hasCurrent = true,
      bool sessionStarted = true,
      bool stopping = false,
      bool handlingCompletion = false,
      bool loading = false,
      bool mediaSessionWatched = false,
      Duration position = const Duration(minutes: 1),
      Duration? duration = const Duration(minutes: 2),
    }) => engineIdleAction(
      hasCurrent: hasCurrent,
      sessionStarted: sessionStarted,
      stopping: stopping,
      handlingCompletion: handlingCompletion,
      loading: loading,
      mediaSessionWatched: mediaSessionWatched,
      position: position,
      duration: duration,
    );

    test('idle at the end of a track is a completion', () {
      expect(
        decide(
          position: const Duration(minutes: 2),
          mediaSessionWatched: false,
        ),
        EngineIdleAction.complete,
      );
    });

    test('desktop idle away from the end never clears the queue', () {
      expect(decide(), EngineIdleAction.ignore);
    });

    test('a watched session turns a mid-track idle into an external stop', () {
      expect(decide(mediaSessionWatched: true), EngineIdleAction.externalStop);
    });

    test('idle during loading or completion handling is ignored', () {
      expect(
        decide(loading: true, position: const Duration(minutes: 2)),
        EngineIdleAction.ignore,
      );
      expect(
        decide(handlingCompletion: true, position: const Duration(minutes: 2)),
        EngineIdleAction.ignore,
      );
    });
  });

  group('shuffledOrder', () {
    test('keeps the current index first and every index exactly once', () {
      final result = shuffledOrder(10, 4, random: Random(7));
      expect(result.first, 4);
      expect(result, hasLength(10));
      expect(result.toSet(), hasLength(10));
      expect(result.every((i) => i >= 0 && i < 10), isTrue);
    });

    test('changes the upcoming order', () {
      final originalRest = [
        ...[0, 1, 2, 3],
        ...[5, 6, 7, 8, 9],
      ];
      final result = shuffledOrder(10, 4, random: Random(7));
      expect(result.skip(1).toList(), isNot(equals(originalRest)));
    });

    test('clamps an out-of-range current index', () {
      final result = shuffledOrder(3, 99, random: Random(1));
      expect(result, hasLength(3));
      expect(result.first, 2);
    });

    test('handles an empty queue', () {
      expect(shuffledOrder(0, 0, random: Random(1)), isEmpty);
    });
  });

  test('download identity is shared by songs and download tasks', () {
    final song = testSong('42');
    expect(song.downloadKey, 'netease\u000042');
    final task = DownloadTask.fromJson({
      'id': 'dl-1',
      'status': 'done',
      'song': {'id': '42', 'source': 'netease'},
    });
    expect(task.songKey, song.downloadKey);
  });

  group('pickRadioCandidate', () {
    Song track(String id, {String source = 'netease'}) => Song(
      id: id,
      name: 'Song $id',
      artist: 'Artist',
      source: source,
      url: 'https://example.com/$id.m4a',
    );

    test('skips the current song and songs already queued', () {
      final current = track('1');
      final queued = [track('2'), track('3')];
      final candidates = [track('1'), track('2'), track('4'), track('3')];
      final pick = pickRadioCandidate(current, queued, candidates);
      expect(pick, isNotNull);
      expect(pick!.id, '4');
    });

    test('skips candidates without a playable url', () {
      final current = track('1');
      final candidates = [
        Song(id: '2', name: 'No url', artist: 'A', source: 'netease'),
        track('3'),
      ];
      final pick = pickRadioCandidate(current, const [], candidates);
      expect(pick, isNotNull);
      expect(pick!.id, '3');
    });

    test('treats the same id on another source as a different song', () {
      final current = track('1');
      final pick = pickRadioCandidate(current, const [], [
        track('1', source: 'qq'),
      ]);
      expect(pick, isNotNull);
      expect(pick!.source, 'qq');
    });

    test('returns null when every candidate is already queued', () {
      final current = track('1');
      final pick = pickRadioCandidate(
        current,
        [track('2')],
        [track('1'), track('2')],
      );
      expect(pick, isNull);
    });
  });

  group('loudness gain', () {
    test('leaves the volume alone without a measurement', () {
      expect(effectiveVolume(0.6, 0), closeTo(0.6, 1e-9));
    });

    test('halves the engine volume for -6 dB', () {
      expect(effectiveVolume(0.8, -6.02), closeTo(0.4, 0.005));
    });

    test('never exceeds the slider range', () {
      expect(effectiveVolume(1, -24), closeTo(0.063, 0.002));
      expect(effectiveVolume(1, 0), 1);
      expect(effectiveVolume(0, -12), 0);
    });
  });
}
