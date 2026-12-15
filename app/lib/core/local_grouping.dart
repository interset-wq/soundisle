import 'models.dart';

/// How the local library list is organised.
enum LocalGroupMode { none, artist, album, folder, rating }

/// How the local song list is ordered.
enum LocalSortMode { added, title, artist, album }

String localSortLabel(LocalSortMode mode) => switch (mode) {
      LocalSortMode.added => '最近添加',
      LocalSortMode.title => '歌曲名',
      LocalSortMode.artist => '歌手',
      LocalSortMode.album => '专辑',
    };

/// A bucket of local songs sharing the same artist or album.
class SongGroup {
  SongGroup({required this.key, required this.title, this.subtitle = ''});

  /// Unique key; for albums it also includes the artist so two releases with
  /// the same name stay separate.
  final String key;
  final String title;

  /// Secondary line, e.g. the artist for an album group.
  final String subtitle;
  final List<Song> songs = [];
}

/// Filters local songs by a free-text query. Every whitespace-separated term
/// must occur in the title, artist, album or file name, so "jay 晴天" narrows
/// down instead of requiring an exact substring. Matching ignores case.
List<Song> filterLocalSongs(List<Song> songs, String query) {
  final terms = query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty)
      .toList();
  if (terms.isEmpty) return songs;
  bool matches(Song song) {
    final haystack = [
      song.name,
      song.artist,
      song.album,
      song.extra['fileName'] ?? '',
    ].join('\u0000').toLowerCase();
    return terms.every(haystack.contains);
  }

  return songs.where(matches).toList();
}

/// Sorts local songs for display. Unknown artists and albums sort under their
/// placeholder names so they appear together instead of first. Ties keep the
/// original order (the backend already sorts by artist and title).
List<Song> sortLocalSongs(List<Song> songs, LocalSortMode mode) {
  if (mode == LocalSortMode.added || songs.length < 2) return songs;
  final indexed = [
    for (var i = 0; i < songs.length; i++) (song: songs[i], order: i),
  ];
  String artistOf(Song song) =>
      (song.artist.trim().isEmpty ? '未知歌手' : song.artist.trim())
          .toLowerCase();
  String albumOf(Song song) =>
      (song.album.trim().isEmpty ? '未知专辑' : song.album.trim())
          .toLowerCase();
  int compare(Song a, Song b) {
    switch (mode) {
      case LocalSortMode.title:
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (byName != 0) return byName;
        return artistOf(a).compareTo(artistOf(b));
      case LocalSortMode.artist:
        final byArtist = artistOf(a).compareTo(artistOf(b));
        if (byArtist != 0) return byArtist;
        final byAlbum = albumOf(a).compareTo(albumOf(b));
        if (byAlbum != 0) return byAlbum;
        return a.name.compareTo(b.name);
      case LocalSortMode.album:
        final byAlbum = albumOf(a).compareTo(albumOf(b));
        if (byAlbum != 0) return byAlbum;
        final byArtist = artistOf(a).compareTo(artistOf(b));
        if (byArtist != 0) return byArtist;
        return a.name.compareTo(b.name);
      case LocalSortMode.added:
        return 0;
    }
  }

  indexed.sort((a, b) {
    final byValue = compare(a.song, b.song);
    return byValue != 0 ? byValue : a.order.compareTo(b.order);
  });
  return [for (final entry in indexed) entry.song];
}

/// The directory a local song lives in, normalised to forward slashes.
///
/// Android content URIs do not carry a real folder hierarchy, so they fall
/// back to the flat "其他" bucket. `file://` URLs (used by the backend for
/// some local entries) are reduced to plain paths first.
String localSongFolder(Song song) {
  final fromExtra = (song.extra['path'] ?? '').trim();
  var raw = fromExtra.isNotEmpty ? fromExtra : song.link.trim();
  if (raw.isEmpty || raw.startsWith('content:')) return '';
  if (raw.startsWith('file://')) {
    raw = raw.substring(7);
    // file:///C:/… keeps a leading slash before the drive letter.
    if (raw.length > 2 && raw.startsWith('/') && raw[2] == ':') {
      raw = raw.substring(1);
    }
  }
  final normalized = raw.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  if (slash <= 0) return '';
  return normalized.substring(0, slash);
}

/// Groups songs for the local library tabs. Order inside a group is preserved
/// (the backend already sorts by artist and title); groups are sorted by name.
List<SongGroup> groupLocalSongs(
  List<Song> songs,
  LocalGroupMode mode, {
  Map<String, int> ratings = const {},
}) {
  if (mode == LocalGroupMode.none || songs.isEmpty) return const [];
  if (mode == LocalGroupMode.rating) {
    // Stars first (5 -> 1), unrated last, so a rated library stays on top and
    // the "未评分" bucket can be expanded when the user wants to rate.
    final byStars = <int, SongGroup>{};
    for (final song in songs) {
      final stars = ratings[song.downloadKey] ?? 0;
      final group = byStars.putIfAbsent(
        stars,
        () => SongGroup(
          key: 'rating:$stars',
          title: stars == 0 ? '未评分' : '$stars 星',
        ),
      );
      group.songs.add(song);
    }
    final ordered = byStars.keys.toList()
      ..sort((a, b) {
        if (a == 0) return 1;
        if (b == 0) return -1;
        return b.compareTo(a);
      });
    return [for (final stars in ordered) byStars[stars]!];
  }
  final groups = <String, SongGroup>{};
  for (final song in songs) {
    final artist = song.artist.trim();
    final album = song.album.trim();
    final String key;
    final String title;
    final String subtitle;
    if (mode == LocalGroupMode.artist) {
      title = artist.isEmpty ? '未知歌手' : artist;
      key = title;
      subtitle = '';
    } else if (mode == LocalGroupMode.folder) {
      final folder = localSongFolder(song);
      final slash = folder.lastIndexOf('/');
      final base = folder.isEmpty ? '' : folder.substring(slash + 1);
      title = base.isEmpty ? '其他' : base;
      key = folder.isEmpty ? 'other' : folder;
      subtitle = folder;
    } else {
      title = album.isEmpty ? '未知专辑' : album;
      key = '$title\u0000${artist.isEmpty ? '未知歌手' : artist}';
      subtitle = artist;
    }
    final group = groups.putIfAbsent(
      key,
      () => SongGroup(key: key, title: title, subtitle: subtitle),
    );
    group.songs.add(song);
  }
  final result = groups.values.toList()
    ..sort((a, b) {
      final byTitle = a.title.compareTo(b.title);
      if (byTitle != 0) return byTitle;
      return a.subtitle.compareTo(b.subtitle);
    });
  return result;
}
