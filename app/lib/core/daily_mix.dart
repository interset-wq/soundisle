import 'dart:math';

import 'models.dart';

/// Assembles the "每日推荐" list from local listening data.
///
/// The day's date seeds the shuffle, so every user sees the same list for the
/// whole day (Apple Music Daily Mix style) without any server support:
/// roughly half from favorites, the rest from recent plays, padded with hot
/// songs when there is not enough history yet.
List<Song> buildDailyMix({
  required List<Song> favorites,
  required List<Song> recent,
  List<Song> filler = const [],
  DateTime? day,
  int target = 30,
}) {
  final now = day ?? DateTime.now();
  final rng = Random(now.year * 10000 + now.month * 100 + now.day);
  final picked = <Song>[];
  final seen = <String>{};
  void add(Song song) {
    if (seen.add(song.key)) picked.add(song);
  }

  final favs = [...favorites]..shuffle(rng);
  for (final song in favs) {
    if (picked.length >= target ~/ 2) break;
    add(song);
  }
  final recents = [...recent]..shuffle(rng);
  for (final song in recents) {
    if (picked.length >= target) break;
    add(song);
  }
  // Top up from favorites again so the mix still reaches [target] when there
  // is not enough recent history.
  for (final song in favs) {
    if (picked.length >= target) break;
    add(song);
  }
  for (final song in filler) {
    if (picked.length >= target) break;
    add(song);
  }
  // Mixed listening order, still deterministic for the day.
  picked.shuffle(rng);
  return picked;
}
