import 'package:flutter_test/flutter_test.dart';

import 'package:soundisle/core/daily_mix.dart';
import 'package:soundisle/core/models.dart';

Song _song(String id, {String source = 'netease'}) => Song(
  id: id,
  name: '歌曲$id',
  artist: '歌手',
  source: source,
);

void main() {
  test('daily mix is deterministic for the same day', () {
    List<Song> build() => buildDailyMix(
      favorites: [_song('a'), _song('b'), _song('c')],
      recent: [_song('d'), _song('e')],
      day: DateTime(2026, 11, 21),
    );
    final a = build();
    final b = build();
    expect(a.map((e) => e.key).toList(), b.map((e) => e.key).toList());
  });

  test('daily mix dedupes by key across favorites and recent', () {
    final mix = buildDailyMix(
      favorites: [_song('a'), _song('b')],
      recent: [_song('b'), _song('c')],
      target: 10,
      day: DateTime(2026, 11, 21),
    );
    expect(mix.map((e) => e.key).toSet().length, mix.length);
    expect(mix.map((e) => e.id).toSet(), {'a', 'b', 'c'});
  });

  test('different days can produce different orders', () {
    final songs = [for (var i = 0; i < 12; i++) _song('$i')];
    final a = buildDailyMix(
      favorites: songs,
      recent: const [],
      day: DateTime(2026, 11, 21),
    );
    final b = buildDailyMix(
      favorites: songs,
      recent: const [],
      day: DateTime(2026, 11, 22),
    );
    expect(a.map((e) => e.id).toList(), isNot(b.map((e) => e.id).toList()));
  });

  test('falls back to filler when there is no local history', () {
    final mix = buildDailyMix(
      favorites: const [],
      recent: const [],
      filler: [_song('h1', source: 'qq'), _song('h2', source: 'qq')],
      day: DateTime(2026, 11, 21),
    );
    expect(mix.map((e) => e.id).toSet(), {'h1', 'h2'});
  });

  test('respects the target size', () {
    final songs = [for (var i = 0; i < 40; i++) _song('$i')];
    final mix = buildDailyMix(
      favorites: songs,
      recent: const [],
      target: 30,
      day: DateTime(2026, 11, 21),
    );
    expect(mix.length, 30);
  });

  test('keeps different sources for the same song id separate', () {
    final mix = buildDailyMix(
      favorites: [_song('x', source: 'netease'), _song('x', source: 'qq')],
      recent: const [],
      target: 10,
      day: DateTime(2026, 11, 21),
    );
    expect(mix.length, 2);
  });
}
