import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/share_service.dart';

void main() {
  test('formatSongShare includes artist, album, source and link', () {
    const song = Song(
      id: '1',
      name: 'Night Drive',
      artist: 'Example Artist',
      album: 'City Lights',
      source: 'netease',
      link: 'https://example.com/song/1',
    );

    expect(
      formatSongShare(song, sourceName: '网易云音乐'),
      'Night Drive - Example Artist\n'
      '专辑：City Lights\n'
      '来源：网易云音乐\n'
      'https://example.com/song/1',
    );
  });

  test('formatSongShare skips empty fields and placeholder artist', () {
    const song = Song(
      id: '2',
      name: 'Local Track',
      artist: '未知歌手',
      source: 'local',
    );

    expect(formatSongShare(song, sourceName: '本地'), 'Local Track\n来源：本地');
  });

  test('formatPlaylistShare lists tracks and caps long playlists', () {
    const songs = [
      Song(id: '1', name: 'One', artist: 'A'),
      Song(id: '2', name: 'Two', artist: 'B'),
      Song(id: '3', name: 'Three', artist: '未知歌手'),
    ];

    final text = formatPlaylistShare(
      name: '通勤',
      description: '早上听',
      sourceName: '网易云音乐',
      songs: songs,
      maxTracks: 2,
    );

    expect(
      text,
      '通勤\n'
      '早上听\n'
      '网易云音乐 · 3 首\n'
      '\n'
      '1. One - A\n'
      '2. Two - B\n'
      '…等 3 首',
    );
  });

  test('formatPlaylistShare tolerates empty collections', () {
    expect(formatPlaylistShare(name: '  ', songs: const []), '歌单\n0 首');
  });
}
