import 'dart:async';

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
  }) async =>
      const Duration(minutes: 3);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('playSong clears loading even when play() never completes', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = PlayerController(_FakeApi(), engine: _StuckPlayPlayer());
    addTearDown(controller.dispose);

    const song = Song(id: 'local-1', name: '本地歌', artist: '歌手', source: 'local');
    await controller
        .playSong(song)
        .timeout(const Duration(seconds: 2));

    expect(controller.loading, isFalse);
    expect(controller.current, song);
    expect(controller.errorText, isNull);
  });
}
