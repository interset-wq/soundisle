import 'package:flutter/foundation.dart';

import 'models.dart';

/// One row of the core's play history: which song started, and when.
@immutable
class PlayHistoryEntry {
  const PlayHistoryEntry({
    required this.song,
    required this.playedAt,
    this.id = 0,
    this.listenedSeconds = 0,
    this.durationSeconds = 0,
    this.completed = false,
    this.skipped = false,
    this.raw = const {},
  });

  final int id;
  final Song song;
  final DateTime playedAt;

  /// Audible seconds accumulated during this play.
  final double listenedSeconds;
  final double durationSeconds;

  /// True when the play reached completion; false on legacy rows.
  final bool completed;

  /// True when playback moved on before completion; false on legacy rows.
  final bool skipped;
  final Map<String, dynamic> raw;

  bool get hasListeningData => listenedSeconds > 0 || completed || skipped;

  factory PlayHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawSong = json["song"];
    return PlayHistoryEntry(
      id: (json["id"] as num?)?.toInt() ?? 0,
      song: rawSong is Map
          ? Song.fromJson(rawSong.cast<String, dynamic>())
          : const Song(id: "", name: "未知曲目", artist: ""),
      playedAt:
          DateTime.tryParse("${json["playedAt"] ?? ""}")?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
      durationSeconds: (json["durationSeconds"] as num?)?.toDouble() ?? 0,
      completed: json["completed"] == true,
      skipped: json["skipped"] == true,
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// Aggregated play count and listening time for one song.
@immutable
class HistoryStat {
  const HistoryStat({
    required this.name,
    required this.artist,
    this.album = "",
    this.source = "",
    this.playCount = 0,
    this.listenedSeconds = 0,
    this.completedPlays = 0,
    this.skippedPlays = 0,
    required this.lastPlayedAt,
    this.song,
    this.raw = const {},
  });

  final String name;
  final String artist;
  final String album;
  final String source;
  final int playCount;
  final double listenedSeconds;
  final int completedPlays;
  final int skippedPlays;
  final DateTime lastPlayedAt;

  /// Full song object of the most recent play; lets the ranked list be queued
  /// directly. Null on histories recorded before this field existed.
  final Song? song;
  final Map<String, dynamic> raw;

  String get key => "$source:$name:$artist";

  factory HistoryStat.fromJson(Map<String, dynamic> json) => HistoryStat(
    name: "${json["name"] ?? "未知曲目"}",
    artist: "${json["artist"] ?? ""}",
    album: "${json["album"] ?? ""}",
    source: "${json["source"] ?? ""}",
    playCount: (json["playCount"] as num?)?.toInt() ?? 0,
    listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
    completedPlays: (json["completedPlays"] as num?)?.toInt() ?? 0,
    skippedPlays: (json["skippedPlays"] as num?)?.toInt() ?? 0,
    lastPlayedAt:
        DateTime.tryParse("${json["lastPlayedAt"] ?? ""}")?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0),
    song: json["song"] is Map
        ? Song.fromJson((json["song"] as Map).cast<String, dynamic>())
        : null,
    raw: Map<String, dynamic>.from(json),
  );
}

/// Play count and listening time ranked by artist.
@immutable
class HistoryArtistStat {
  const HistoryArtistStat({
    required this.name,
    this.playCount = 0,
    this.uniqueSongs = 0,
    this.listenedSeconds = 0,
    this.raw = const {},
  });

  final String name;
  final int playCount;
  final int uniqueSongs;
  final double listenedSeconds;
  final Map<String, dynamic> raw;

  factory HistoryArtistStat.fromJson(Map<String, dynamic> json) =>
      HistoryArtistStat(
        name: "${json["name"] ?? ""}",
        playCount: (json["playCount"] as num?)?.toInt() ?? 0,
        uniqueSongs: (json["uniqueSongs"] as num?)?.toInt() ?? 0,
        listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
        raw: Map<String, dynamic>.from(json),
      );
}

/// Play count and listening time ranked by album.
@immutable
class HistoryAlbumStat {
  const HistoryAlbumStat({
    required this.name,
    this.artist = "",
    this.playCount = 0,
    this.listenedSeconds = 0,
    this.raw = const {},
  });

  final String name;
  final String artist;
  final int playCount;
  final double listenedSeconds;
  final Map<String, dynamic> raw;

  factory HistoryAlbumStat.fromJson(Map<String, dynamic> json) =>
      HistoryAlbumStat(
        name: "${json["name"] ?? ""}",
        artist: "${json["artist"] ?? ""}",
        playCount: (json["playCount"] as num?)?.toInt() ?? 0,
        listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
        raw: Map<String, dynamic>.from(json),
      );
}

/// Play count and listening time ranked by provider.
@immutable
class HistorySourceStat {
  const HistorySourceStat({
    required this.source,
    this.playCount = 0,
    this.uniqueSongs = 0,
    this.listenedSeconds = 0,
    this.raw = const {},
  });

  final String source;
  final int playCount;
  final int uniqueSongs;
  final double listenedSeconds;
  final Map<String, dynamic> raw;

  factory HistorySourceStat.fromJson(Map<String, dynamic> json) =>
      HistorySourceStat(
        source: "${json["source"] ?? ""}",
        playCount: (json["playCount"] as num?)?.toInt() ?? 0,
        uniqueSongs: (json["uniqueSongs"] as num?)?.toInt() ?? 0,
        listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
        raw: Map<String, dynamic>.from(json),
      );
}

/// One local calendar day on the listening activity chart.
@immutable
class HistoryDayStat {
  const HistoryDayStat({
    required this.date,
    this.plays = 0,
    this.listenedSeconds = 0,
    this.raw = const {},
  });

  final String date;
  final int plays;
  final double listenedSeconds;
  final Map<String, dynamic> raw;

  DateTime? get day => DateTime.tryParse(date);

  factory HistoryDayStat.fromJson(Map<String, dynamic> json) => HistoryDayStat(
    date: "${json["date"] ?? ""}",
    plays: (json["plays"] as num?)?.toInt() ?? 0,
    listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
    raw: Map<String, dynamic>.from(json),
  );
}

/// One local hour-of-day bucket.
@immutable
class HistoryHourStat {
  const HistoryHourStat({
    required this.hour,
    this.plays = 0,
    this.listenedSeconds = 0,
    this.raw = const {},
  });

  final int hour;
  final int plays;
  final double listenedSeconds;
  final Map<String, dynamic> raw;

  factory HistoryHourStat.fromJson(Map<String, dynamic> json) =>
      HistoryHourStat(
        hour: (json["hour"] as num?)?.toInt() ?? 0,
        plays: (json["plays"] as num?)?.toInt() ?? 0,
        listenedSeconds: (json["listenedSeconds"] as num?)?.toDouble() ?? 0,
        raw: Map<String, dynamic>.from(json),
      );
}

/// Totals behind the listening statistics view.
@immutable
class PlaybackStats {
  const PlaybackStats({
    this.totalPlays = 0,
    this.uniqueSongs = 0,
    this.totalListenedSeconds = 0,
    this.todayListenedSeconds = 0,
    this.weekListenedSeconds = 0,
    this.todayPlays = 0,
    this.weekPlays = 0,
    this.activeDays = 0,
    this.completedPlays = 0,
    this.skippedPlays = 0,
    this.completionRate = 0,
    this.top = const [],
    this.topArtists = const [],
    this.topAlbums = const [],
    this.topSources = const [],
    this.daily = const [],
    this.hourly = const [],
    this.raw = const {},
  });

  final int totalPlays;
  final int uniqueSongs;
  final double totalListenedSeconds;
  final double todayListenedSeconds;
  final double weekListenedSeconds;
  final int todayPlays;
  final int weekPlays;
  final int activeDays;
  final int completedPlays;
  final int skippedPlays;
  final double completionRate;
  final List<HistoryStat> top;
  final List<HistoryArtistStat> topArtists;
  final List<HistoryAlbumStat> topAlbums;
  final List<HistorySourceStat> topSources;
  final List<HistoryDayStat> daily;
  final List<HistoryHourStat> hourly;
  final Map<String, dynamic> raw;

  factory PlaybackStats.fromJson(Map<String, dynamic> json) => PlaybackStats(
    totalPlays: (json["totalPlays"] as num?)?.toInt() ?? 0,
    uniqueSongs: (json["uniqueSongs"] as num?)?.toInt() ?? 0,
    totalListenedSeconds:
        (json["totalListenedSeconds"] as num?)?.toDouble() ?? 0,
    todayListenedSeconds:
        (json["todayListenedSeconds"] as num?)?.toDouble() ?? 0,
    weekListenedSeconds: (json["weekListenedSeconds"] as num?)?.toDouble() ?? 0,
    todayPlays: (json["todayPlays"] as num?)?.toInt() ?? 0,
    weekPlays: (json["weekPlays"] as num?)?.toInt() ?? 0,
    activeDays: (json["activeDays"] as num?)?.toInt() ?? 0,
    completedPlays: (json["completedPlays"] as num?)?.toInt() ?? 0,
    skippedPlays: (json["skippedPlays"] as num?)?.toInt() ?? 0,
    completionRate: (json["completionRate"] as num?)?.toDouble() ?? 0,
    top: (json["top"] as List? ?? const [])
        .map((e) => HistoryStat.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    topArtists: (json["topArtists"] as List? ?? const [])
        .map(
          (e) => HistoryArtistStat.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList(),
    topAlbums: (json["topAlbums"] as List? ?? const [])
        .map(
          (e) => HistoryAlbumStat.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList(),
    topSources: (json["topSources"] as List? ?? const [])
        .map(
          (e) => HistorySourceStat.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList(),
    daily: (json["daily"] as List? ?? const [])
        .map((e) => HistoryDayStat.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    hourly: (json["hourly"] as List? ?? const [])
        .map(
          (e) => HistoryHourStat.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList(),
    raw: Map<String, dynamic>.from(json),
  );
}
