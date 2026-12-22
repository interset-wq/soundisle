import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';

/// API stub: one local song, one playable stream, no lyrics.
class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://127.0.0.1:1', token: 'test');

  @override
  Future<PlayInfo> play(Song song) async =>
      const PlayInfo(url: 'http://127.0.0.1:1/stream', ext: 'mp3');

  @override
  Future<String> lyric(Song song) async => '';

  @override
  String coverUrl(String? raw, {String source = ''}) => '';
}

/// Mirrors the platform behaviour behind the reported bug: the source loads
/// and playback starts, but `play()` never returns its future.
class _StuckPlayPlayer extends AudioPlayer {
  final _never = Completer<void>();

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async => const Duration(minutes: 3);

  @override
  Future<void> play() => _never.future;

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> seek(Duration? position, {int? index}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// Records volume commands so the startup policy can be asserted without an
/// audio backend.
class _VolumeRecordingPlayer extends _StuckPlayPlayer {
  final volumes = <double>[];

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('startup volume stays below full blast', () async {
    SharedPreferences.setMockInitialValues({});
    final engine = _VolumeRecordingPlayer();
    final controller = PlayerController(_FakeApi(), engine: engine);
    addTearDown(controller.dispose);

    expect(PlayerController.defaultVolume, lessThan(1.0));
    expect(controller.volume, PlayerController.defaultVolume);
    // The engine is told the same value as soon as the controller is built.
    expect(engine.volumes, [PlayerController.defaultVolume]);

    await controller.setVolume(1.7);
    expect(controller.volume, 1.0);
    await controller.setVolume(0.25);
    expect(controller.volume, 0.25);
    expect(engine.volumes.last, 0.25);
  });

  test('playSong clears loading even when play() never completes', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);

    const song = Song(
      id: 'local-1',
      name: '本地歌',
      artist: '歌手',
      source: 'local',
    );
    await controller.playSong(song).timeout(const Duration(seconds: 2));

    expect(controller.loading, isFalse);
    expect(controller.current, song);
    expect(controller.errorText, isNull);
  });

  test('updateSong refreshes the current track and its queue entry', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);

    const original = Song(
      id: 'local-1',
      name: '旧标题',
      artist: '旧歌手',
      source: 'local',
      extra: {'path': '/music/a.mp3'},
    );
    const other = Song(
      id: 'local-2',
      name: '另一首',
      artist: '歌手',
      source: 'local',
    );
    await controller
        .playSong(original, queue: [original, other])
        .timeout(const Duration(seconds: 2));

    final updated = Song(
      id: original.id,
      name: '新标题',
      artist: '新歌手',
      album: '新专辑',
      source: 'local',
      cover: '/api/v1/library/cover?path=a&v=2',
      extra: const {'path': '/music/a.mp3', 'hasCover': '1'},
    );
    controller.updateSong(updated);

    expect(controller.current?.name, '新标题');
    expect(controller.current?.extra['hasCover'], '1');
    expect(controller.queue.length, 2);
    expect(controller.queue.first.name, '新标题');
    expect(controller.queue.last.name, '另一首');
  });

  test('play mode cycles through mutually exclusive modes', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);

    const songs = [
      Song(id: 'local-1', name: '第一首', artist: '歌手', source: 'local'),
      Song(id: 'local-2', name: '第二首', artist: '歌手', source: 'local'),
      Song(id: 'local-3', name: '第三首', artist: '歌手', source: 'local'),
    ];
    await controller
        .playSong(songs[0], queue: songs)
        .timeout(const Duration(seconds: 2));

    expect(controller.playMode, PlaybackMode.sequential);
    expect(controller.repeatMode, PlaybackRepeatMode.off);

    controller.cyclePlayMode();
    expect(controller.playMode, PlaybackMode.repeatAll);
    expect(controller.shuffle, isFalse);
    expect(controller.repeatMode, PlaybackRepeatMode.all);

    controller.cyclePlayMode();
    expect(controller.playMode, PlaybackMode.repeatOne);
    expect(controller.shuffle, isFalse);
    expect(controller.repeatMode, PlaybackRepeatMode.one);

    controller.cyclePlayMode();
    expect(controller.playMode, PlaybackMode.shuffle);
    expect(controller.shuffle, isTrue);
    expect(controller.repeatMode, PlaybackRepeatMode.all);

    controller.cyclePlayMode();
    expect(controller.playMode, PlaybackMode.sequential);
    expect(controller.shuffle, isFalse);
    expect(controller.repeatMode, PlaybackRepeatMode.off);
    expect(controller.current?.key, songs[0].key);
  });

  test('starting a list with shuffle on keeps the queue order', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(
      _FakeApi(),
      engine: _StuckPlayPlayer(),
      random: Random(1),
    );
    addTearDown(controller.dispose);
    controller.shuffle = true;

    final songs = List.generate(
      8,
      (i) =>
          Song(id: 's$i', name: 'Song $i', artist: 'Artist', source: 'local'),
    );
    await controller
        .playSong(songs[5], queue: songs, startIndex: 5)
        .timeout(const Duration(seconds: 2));

    // 主流语义：随机不重排队列，队列保持原序，从选中曲目继续。
    expect(controller.index, 5);
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
  });

  test('an explicit queue can skip shuffling', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(
      _FakeApi(),
      engine: _StuckPlayPlayer(),
      random: Random(1),
    );
    addTearDown(controller.dispose);
    controller.shuffle = true;

    final songs = List.generate(
      5,
      (i) =>
          Song(id: 's$i', name: 'Song $i', artist: 'Artist', source: 'local'),
    );
    await controller
        .playSong(songs[2], queue: songs, startIndex: 2, shuffleRest: false)
        .timeout(const Duration(seconds: 2));

    expect(controller.index, 2);
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
  });

  test('turning shuffle off keeps the list order and position', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(
      _FakeApi(),
      engine: _StuckPlayPlayer(),
      random: Random(1),
    );
    addTearDown(controller.dispose);
    controller.shuffle = true;

    final songs = List.generate(
      8,
      (i) =>
          Song(id: 's$i', name: 'Song $i', artist: 'Artist', source: 'local'),
    );
    await controller
        .playSong(songs[3], queue: songs, startIndex: 3)
        .timeout(const Duration(seconds: 2));
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
    expect(controller.index, 3);

    controller.toggleShuffle();

    expect(controller.shuffle, isFalse);
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
    expect(controller.index, 3);
  });

  test('toggling shuffle on and off keeps the current song playing', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(
      _FakeApi(),
      engine: _StuckPlayPlayer(),
      random: Random(2),
    );
    addTearDown(controller.dispose);

    final songs = List.generate(
      6,
      (i) =>
          Song(id: 's$i', name: 'Song $i', artist: 'Artist', source: 'local'),
    );
    await controller
        .playSong(songs[2], queue: songs, startIndex: 2)
        .timeout(const Duration(seconds: 2));

    controller.toggleShuffle();
    expect(controller.shuffle, isTrue);
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
    expect(controller.index, 2);

    controller.toggleShuffle();
    expect(controller.shuffle, isFalse);
    expect(
      controller.queue.map((e) => e.key).toList(),
      songs.map((e) => e.key).toList(),
    );
    expect(controller.index, 2);
  });

  test('next and previous keep duplicate queue entries distinct', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);

    const repeated = Song(
      id: 'local-1',
      name: '重复的歌曲',
      artist: '歌手',
      source: 'local',
    );
    const other = Song(
      id: 'local-2',
      name: '另一首',
      artist: '歌手',
      source: 'local',
    );
    final queue = <Song>[repeated, other, repeated];
    await controller
        .playSong(repeated, queue: queue, startIndex: 0)
        .timeout(const Duration(seconds: 2));

    // Looking the song up by key would always land on the first copy, so
    // "next" stayed stuck on the same track when a queue had duplicates.
    await controller.next().timeout(const Duration(seconds: 2));
    expect(controller.index, 1);
    expect(controller.current?.key, other.key);

    await controller.next().timeout(const Duration(seconds: 2));
    expect(controller.index, 2);
    expect(controller.current?.key, repeated.key);

    await controller.previous().timeout(const Duration(seconds: 2));
    expect(controller.index, 1);
    expect(controller.current?.key, other.key);
  });

  // Feedback: `queue remove 0` looked successful but the playing track stayed.
  // The core dropped index 0 from the JSON command; once the app receives the
  // command, removing the current entry must advance playback instead of
  // leaving the old track running.
  test('removing the playing track advances to the next one', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);
    final first = Song(
      id: 'local:a',
      name: '晴天',
      artist: '周杰伦',
      album: '',
      duration: 200,
      source: 'local',
    );
    final second = Song(
      id: 'local:b',
      name: '稻香',
      artist: '周杰伦',
      album: '',
      duration: 200,
      source: 'local',
    );
    controller.queue = [first, second];
    controller.index = 0;
    controller.current = first;

    controller.removeFromQueue(0);
    await Future<void>.delayed(Duration.zero);

    expect(controller.queue.map((song) => song.id), ['local:b']);
    expect(controller.index, 0);
    expect(controller.current?.id, 'local:b');
  });

  // Feedback: replacing one queue entry used to be insert + remove, and a
  // wrong index deleted innocent tracks. `queue set` must swap in place.
  test('replaceAt swaps one entry without touching playback', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);
    const first = Song(
      id: 'local:a',
      name: '晴天',
      artist: '周杰伦',
      source: 'local',
    );
    const second = Song(
      id: 'local:b',
      name: '稻香',
      artist: '周杰伦',
      source: 'local',
    );
    const third = Song(
      id: 'local:c',
      name: '七里香',
      artist: '周杰伦',
      source: 'local',
    );
    const replacement = Song(
      id: 'local:x',
      name: '夜曲',
      artist: '周杰伦',
      source: 'local',
    );
    controller.queue = [first, second, third];
    controller.index = 1;
    controller.current = second;

    controller.replaceAt(2, replacement);

    expect(controller.queue.map((song) => song.id), [
      'local:a',
      'local:b',
      'local:x',
    ]);
    expect(controller.index, 1);
    expect(controller.current?.id, 'local:b');
  });

  test('replaceAt on the playing entry starts the replacement', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);
    const first = Song(
      id: 'local:a',
      name: '晴天',
      artist: '周杰伦',
      source: 'local',
    );
    const replacement = Song(
      id: 'local:x',
      name: '夜曲',
      artist: '周杰伦',
      source: 'local',
    );
    controller.queue = [first];
    controller.index = 0;
    controller.current = first;

    controller.replaceAt(0, replacement);
    await Future<void>.delayed(Duration.zero);

    expect(controller.queue.single.id, 'local:x');
    expect(controller.current?.id, 'local:x');
  });

  // Feedback: removing several entries used to be repeated single removes,
  // which shifted indexes and could restart playback once per entry.
  test(
    'removeManyFromQueue removes a batch and keeps the playing index',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = PlayerController(
        _FakeApi(),
        engine: _StuckPlayPlayer(),
      );
      addTearDown(controller.dispose);
      const a = Song(id: 'local:a', name: 'A', artist: 'x', source: 'local');
      const b = Song(id: 'local:b', name: 'B', artist: 'x', source: 'local');
      const c = Song(id: 'local:c', name: 'C', artist: 'x', source: 'local');
      const d = Song(id: 'local:d', name: 'D', artist: 'x', source: 'local');
      controller.queue = [a, b, c, d];
      controller.index = 2;
      controller.current = c;

      controller.removeManyFromQueue([0, 3]);

      expect(controller.queue.map((song) => song.id), ['local:b', 'local:c']);
      expect(controller.index, 1);
      expect(controller.current?.id, 'local:c');
    },
  );

  test(
    'removeManyFromQueue advances when the playing entry is removed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = PlayerController(
        _FakeApi(),
        engine: _StuckPlayPlayer(),
      );
      addTearDown(controller.dispose);
      const a = Song(id: 'local:a', name: 'A', artist: 'x', source: 'local');
      const b = Song(id: 'local:b', name: 'B', artist: 'x', source: 'local');
      const c = Song(id: 'local:c', name: 'C', artist: 'x', source: 'local');
      controller.queue = [a, b, c];
      controller.index = 1;
      controller.current = b;

      controller.removeManyFromQueue([1, 2]);
      await Future<void>.delayed(Duration.zero);

      expect(controller.queue.map((song) => song.id), ['local:a']);
      expect(controller.index, 0);
      expect(controller.current?.id, 'local:a');
    },
  );
}
