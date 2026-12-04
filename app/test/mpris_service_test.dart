import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/mpris_service.dart';
import 'package:soundisle/core/player_controller.dart';

Song _song({
  String source = 'kugou',
  String id = 'abc123',
  String name = '七里香',
}) {
  return Song(id: id, name: name, artist: '周杰伦', source: source);
}

void main() {
  test('playback status distinguishes idle from paused', () {
    expect(mprisPlaybackStatus(playing: true, hasSong: true), 'Playing');
    expect(mprisPlaybackStatus(playing: false, hasSong: true), 'Paused');
    expect(mprisPlaybackStatus(playing: false, hasSong: false), 'Stopped');
    expect(mprisPlaybackStatus(playing: true, hasSong: false), 'Playing');
  });

  test('loop status maps every app repeat mode', () {
    expect(mprisLoopStatus(PlaybackRepeatMode.off), 'None');
    expect(mprisLoopStatus(PlaybackRepeatMode.all), 'Playlist');
    expect(mprisLoopStatus(PlaybackRepeatMode.one), 'Track');
  });

  test('track ids are valid object paths and stable per song', () {
    final first = mprisTrackID(_song());
    expect(first, mprisTrackID(_song()));
    expect(first, matches(RegExp(r'^/org/soundisle/track/[0-9a-f]{8}$')));
    expect(first, isNot(mprisTrackID(_song(id: 'other'))));
    expect(first, isNot(mprisTrackID(_song(source: 'qq'))));
  });
}
