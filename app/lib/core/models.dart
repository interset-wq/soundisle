import 'package:flutter/foundation.dart';

export 'source_capabilities.dart';

@immutable
class Song {
  const Song({
    required this.id,
    required this.name,
    required this.artist,
    this.album = '',
    this.albumId = '',
    this.duration = 0,
    this.size = 0,
    this.bitrate = 0,
    this.source = '',
    this.url = '',
    this.ext = '',
    this.cover = '',
    this.link = '',
    this.extra = const {},
    this.isVip = false,
    this.isInvalid = false,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String artist;
  final String album;
  final String albumId;
  final int duration;
  final int size;
  final int bitrate;
  final String source;
  final String url;
  final String ext;
  final String cover;
  final String link;
  final Map<String, String> extra;
  final bool isVip;
  final bool isInvalid;

  /// Original API object, including fields this model does not know about yet.
  /// [toJson] merges it back so provider fields survive a client round-trip.
  final Map<String, dynamic> raw;

  String get key => '$source:$id';

  /// Identity used by the backend download index (`source\0id`).
  String get downloadKey => '$source\u0000$id';

  bool get needsBilibiliMetadata =>
      source == 'bilibili' &&
      extra['needs_metadata'] == 'true' &&
      extra['meta_confirmed'] != 'true';

  /// Additive cleaned title for providers whose raw name is video metadata
  /// (Bilibili). Falls back to the raw field when no display helper exists.
  String get displayName {
    if (needsBilibiliMetadata) {
      final cleaned = (extra['display_name'] ?? extra['raw_title'] ?? '')
          .trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return name;
  }

  String get displayArtist {
    if (needsBilibiliMetadata) {
      final cleaned = (extra['display_artist'] ?? extra['uploader'] ?? '')
          .trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return artist;
  }

  bool get isPreview {
    if (source == 'bilibili') return false;
    if (extra['preview'] == 'true' || extra['preview_only'] == 'true') {
      return true;
    }
    return source == 'apple';
  }

  String get durationText {
    if (duration <= 0) return '--:--';
    final m = duration ~/ 60;
    final s = duration % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  factory Song.fromJson(
    Map<String, dynamic> json, {
    String fallbackSource = '',
  }) {
    final rawExtra = json['extra'];
    final extra = <String, String>{};
    if (rawExtra is Map) {
      rawExtra.forEach((key, value) {
        if (value != null) extra['$key'] = '$value';
      });
    }
    final rawSource = '${json['source'] ?? ''}'.trim();
    return Song(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? '未知歌曲'}',
      artist: '${json['artist'] ?? '未知歌手'}',
      album: '${json['album'] ?? ''}',
      albumId: '${json['album_id'] ?? ''}',
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      size: (json['size'] as num?)?.toInt() ?? 0,
      bitrate: (json['bitrate'] as num?)?.toInt() ?? 0,
      source: rawSource.isEmpty ? fallbackSource : rawSource,
      url: '${json['url'] ?? ''}',
      ext: '${json['ext'] ?? ''}',
      cover: '${json['cover'] ?? ''}',
      link: '${json['link'] ?? ''}',
      extra: extra,
      isVip: json['is_vip'] == true,
      isInvalid: json['is_invalid'] == true,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final json = Map<String, dynamic>.from(raw);
    json.addAll({
      'id': id,
      'name': name,
      'artist': artist,
      'album': album,
      'album_id': albumId,
      'duration': duration,
      'size': size,
      'bitrate': bitrate,
      'source': source,
      'url': url,
      'ext': ext,
      'cover': cover,
      'link': link,
      'extra': extra,
      'is_vip': isVip,
    });
    if (isInvalid || raw.containsKey('is_invalid')) {
      json['is_invalid'] = isInvalid;
    }
    return json;
  }

  @override
  bool operator ==(Object other) =>
      other is Song && other.source == source && other.id == id;

  @override
  int get hashCode => Object.hash(source, id);

  /// Returns a copy with edited display metadata. Playback identity
  /// (`source`/`id`) stays the same, which keeps download and queue keys stable.
  Song copyWith({
    String? name,
    String? artist,
    String? album,
    Map<String, String>? extra,
  }) => Song(
    id: id,
    name: name ?? this.name,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    albumId: albumId,
    duration: duration,
    size: size,
    bitrate: bitrate,
    source: source,
    url: url,
    ext: ext,
    cover: cover,
    link: link,
    extra: extra ?? this.extra,
    isVip: isVip,
    isInvalid: isInvalid,
    raw: raw,
  );
}

/// Splits a provider's combined artist field into individual names.
///
/// Sources join collaborators with different punctuation (`;`, `/`, `、`, `,`)
/// and sometimes a `feat.`/`ft.` marker. Searching the combined string finds
/// nothing, so the player renders one link per artist instead.
List<String> splitArtistNames(String raw) {
  final marked = raw
      .replaceAll(
        RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+', caseSensitive: false),
        '\u0000',
      )
      // Chinese providers also join collaborators with "&" (e.g.
      // "张韶涵&潘玮柏"). Only split when it has no spaces around it so band
      // names such as "Simon & Garfunkel" stay together.
      .replaceAllMapped(
        RegExp(r'(\S)[&＆](\S)'),
        (match) => '${match[1]}\u0000${match[2]}',
      )
      .replaceAll(RegExp(r'[;；/／、,，|｜]'), '\u0000');
  return marked
      .split('\u0000')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);
}

@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.cover = '',
    this.trackCount = 0,
    this.playCount = 0,
    this.creator = '',
    this.description = '',
    this.source = '',
    this.link = '',
    this.extra = const {},
    this.raw = const {},
  });

  final String id;
  final String name;
  final String cover;
  final int trackCount;
  final int playCount;
  final String creator;
  final String description;
  final String source;
  final String link;
  final Map<String, String> extra;

  /// Original API object so unknown provider fields survive a round-trip.
  final Map<String, dynamic> raw;

  String get key => '$source:$id';

  factory Playlist.fromJson(
    Map<String, dynamic> json, {
    String fallbackSource = '',
  }) {
    final rawExtra = json['extra'];
    final extra = <String, String>{};
    if (rawExtra is Map) {
      rawExtra.forEach((key, value) {
        if (value != null) extra['$key'] = '$value';
      });
    }
    final rawSource = '${json['source'] ?? ''}'.trim();
    return Playlist(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? '未命名歌单'}',
      cover: '${json['cover'] ?? ''}',
      trackCount: (json['track_count'] as num?)?.toInt() ?? 0,
      playCount: (json['play_count'] as num?)?.toInt() ?? 0,
      creator: '${json['creator'] ?? ''}',
      description: '${json['description'] ?? ''}',
      source: rawSource.isEmpty ? fallbackSource : rawSource,
      link: '${json['link'] ?? ''}',
      extra: extra,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final json = Map<String, dynamic>.from(raw);
    json.addAll({
      'id': id,
      'name': name,
      'cover': cover,
      'track_count': trackCount,
      'play_count': playCount,
      'creator': creator,
      'description': description,
      'source': source,
      'link': link,
      'extra': extra,
    });
    return json;
  }
}

@immutable
class TopList {
  const TopList({
    required this.id,
    required this.name,
    this.cover = '',
    this.description = '',
    this.updateFrequency = '',
    this.trackCount = 0,
    this.playCount = 0,
    this.source = '',
    this.link = '',
    this.extra = const {},
    this.raw = const {},
  });

  final String id;
  final String name;
  final String cover;
  final String description;
  final String updateFrequency;
  final int trackCount;
  final int playCount;
  final String source;
  final String link;
  final Map<String, String> extra;
  final Map<String, dynamic> raw;

  factory TopList.fromJson(
    Map<String, dynamic> json, {
    String fallbackSource = '',
  }) {
    final rawExtra = json['extra'];
    final extra = <String, String>{};
    if (rawExtra is Map) {
      rawExtra.forEach((key, value) {
        if (value != null) extra['$key'] = '$value';
      });
    }
    final rawSource = '${json['source'] ?? ''}'.trim();
    return TopList(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      cover: '${json['cover'] ?? ''}',
      description: '${json['description'] ?? ''}',
      updateFrequency: '${json['update_frequency'] ?? ''}',
      trackCount: (json['track_count'] as num?)?.toInt() ?? 0,
      playCount: (json['play_count'] as num?)?.toInt() ?? 0,
      source: rawSource.isEmpty ? fallbackSource : rawSource,
      link: '${json['link'] ?? ''}',
      extra: extra,
      raw: Map<String, dynamic>.from(json),
    );
  }
}

@immutable
class PlaylistCategory {
  const PlaylistCategory({
    required this.id,
    required this.name,
    this.group = '',
    this.source = '',
    this.count = 0,
    this.hot = false,
    this.extra = const {},
    this.raw = const {},
  });

  final String id;
  final String name;
  final String group;
  final String source;
  final int count;
  final bool hot;
  final Map<String, String> extra;
  final Map<String, dynamic> raw;

  factory PlaylistCategory.fromJson(
    Map<String, dynamic> json, {
    String fallbackSource = '',
  }) {
    final rawExtra = json['extra'];
    final extra = <String, String>{};
    if (rawExtra is Map) {
      rawExtra.forEach((key, value) {
        if (value != null) extra['$key'] = '$value';
      });
    }
    final rawSource = '${json['source'] ?? ''}'.trim();
    return PlaylistCategory(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      group: '${json['group'] ?? ''}',
      source: rawSource.isEmpty ? fallbackSource : rawSource,
      count: (json['count'] as num?)?.toInt() ?? 0,
      hot: json['hot'] == true,
      extra: extra,
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class TopListGroup {
  const TopListGroup({
    required this.source,
    required this.name,
    this.lists = const [],
    this.error = '',
    this.raw = const {},
  });

  final String source;
  final String name;
  final List<TopList> lists;
  final String error;
  final Map<String, dynamic> raw;

  factory TopListGroup.fromJson(Map<String, dynamic> json) {
    final source = '${json['source'] ?? ''}';
    return TopListGroup(
      source: source,
      name: '${json['name'] ?? ''}',
      lists: (json['lists'] as List? ?? const [])
          .map(
            (e) => TopList.fromJson(
              (e as Map).cast<String, dynamic>(),
              fallbackSource: source,
            ),
          )
          .toList(),
      error: '${json['error'] ?? ''}',
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class CategoryGroup {
  const CategoryGroup({
    required this.source,
    required this.name,
    this.categories = const [],
    this.error = '',
    this.raw = const {},
  });

  final String source;
  final String name;
  final List<PlaylistCategory> categories;
  final String error;
  final Map<String, dynamic> raw;

  factory CategoryGroup.fromJson(Map<String, dynamic> json) {
    final source = '${json['source'] ?? ''}';
    return CategoryGroup(
      source: source,
      name: '${json['name'] ?? ''}',
      categories: (json['categories'] as List? ?? const [])
          .map(
            (e) => PlaylistCategory.fromJson(
              (e as Map).cast<String, dynamic>(),
              fallbackSource: source,
            ),
          )
          .toList(),
      error: '${json['error'] ?? ''}',
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class SourceResult {
  const SourceResult({
    required this.source,
    required this.name,
    this.songs = const [],
    this.playlists = const [],
    this.error = '',
    this.skipped = false,
    this.skipReason = '',
    this.tookMs = 0,
    this.raw = const {},
  });

  final String source;
  final String name;
  final List<Song> songs;
  final List<Playlist> playlists;
  final String error;
  final bool skipped;
  final String skipReason;
  final int tookMs;
  final Map<String, dynamic> raw;

  factory SourceResult.fromJson(Map<String, dynamic> json) {
    final source = '${json['source'] ?? ''}';
    return SourceResult(
      source: source,
      name: '${json['name'] ?? ''}',
      songs: (json['songs'] as List? ?? const [])
          .map(
            (e) => Song.fromJson(
              (e as Map).cast<String, dynamic>(),
              fallbackSource: source,
            ),
          )
          .toList(),
      playlists: (json['playlists'] as List? ?? const [])
          .map(
            (e) => Playlist.fromJson(
              (e as Map).cast<String, dynamic>(),
              fallbackSource: source,
            ),
          )
          .toList(),
      error: '${json['error'] ?? ''}',
      skipped: json['skipped'] == true,
      skipReason: '${json['skipReason'] ?? ''}',
      tookMs: (json['tookMs'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class SearchResponse {
  const SearchResponse({
    this.query = '',
    this.type = '',
    this.quality = '',
    this.groups = const [],
    this.results = const [],
    this.total = 0,
    this.tookMs = 0,
    this.raw = const {},
  });

  final String query;
  final String type;
  final String quality;
  final List<SourceResult> groups;

  /// Additive backend ranking. Raw provider rows stay in [groups]; the client
  /// may derive its own display aggregation from them.
  final List<Song> results;
  final int total;
  final int tookMs;
  final Map<String, dynamic> raw;

  List<Song> get songs => groups.expand((g) => g.songs).toList();
  List<Playlist> get playlists => groups.expand((g) => g.playlists).toList();

  factory SearchResponse.fromJson(Map<String, dynamic> json) => SearchResponse(
    query: '${json['query'] ?? ''}',
    type: '${json['type'] ?? ''}',
    quality: '${json['quality'] ?? ''}',
    groups: (json['groups'] as List? ?? const [])
        .map((e) => SourceResult.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    results: (json['results'] as List? ?? const [])
        .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    total: (json['total'] as num?)?.toInt() ?? 0,
    tookMs: (json['tookMs'] as num?)?.toInt() ?? 0,
    raw: Map<String, dynamic>.from(json),
  );
}

class DetailResponse {
  const DetailResponse({
    this.type = '',
    this.source = '',
    this.playlist,
    this.song,
    this.songs = const [],
    this.raw = const {},
  });

  final String type;

  /// Additive provider source context from the core; used as a fallback when a
  /// relayed provider row kept an empty raw `source` field.
  final String source;
  final Playlist? playlist;
  final Song? song;
  final List<Song> songs;
  final Map<String, dynamic> raw;

  factory DetailResponse.fromJson(
    Map<String, dynamic> json, {
    String fallbackSource = '',
  }) {
    final source = '${json['source'] ?? ''}'.trim().isNotEmpty
        ? '${json['source']}'
        : fallbackSource;
    return DetailResponse(
      type: '${json['type'] ?? ''}',
      source: source,
      playlist: json['playlist'] is Map
          ? Playlist.fromJson(
              (json['playlist'] as Map).cast<String, dynamic>(),
              fallbackSource: source,
            )
          : null,
      song: json['song'] is Map
          ? Song.fromJson(
              (json['song'] as Map).cast<String, dynamic>(),
              fallbackSource: source,
            )
          : null,
      songs: (json['songs'] as List? ?? const [])
          .map(
            (e) => Song.fromJson(
              (e as Map).cast<String, dynamic>(),
              fallbackSource: source,
            ),
          )
          .toList(),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

class Collection {
  const Collection({
    required this.id,
    required this.name,
    this.cover = '',
    this.isFavorites = false,
    this.songs = const [],
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String cover;
  final bool isFavorites;
  final List<Song> songs;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final Map<String, dynamic> raw;

  factory Collection.fromJson(Map<String, dynamic> json) => Collection(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    cover: '${json['cover'] ?? ''}',
    isFavorites: json['isFavorites'] == true,
    songs: (json['songs'] as List? ?? const [])
        .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    createdAt: DateTime.tryParse('${json['createdAt'] ?? ''}')?.toLocal(),
    updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}')?.toLocal(),
    raw: Map<String, dynamic>.from(json),
  );
}

/// Outcome of asking the backend to download one or more songs. Songs that
/// are already queued or already on disk are skipped, so the UI can tell the
/// user why a repeated tap did not create another task.
class DownloadEnqueueResult {
  const DownloadEnqueueResult({
    required this.queued,
    required this.skipped,
    this.needsMetadata = 0,
    this.total = 0,
    this.minBitrate = 0,
    this.preferLossless = false,
    this.tasks = const [],
    this.raw = const {},
  });

  final int queued;
  final int skipped;

  /// Bilibili entries held back because their video title is not reliable song
  /// metadata.
  final int needsMetadata;
  final int total;
  final int minBitrate;
  final bool preferLossless;
  final List<DownloadTask> tasks;
  final Map<String, dynamic> raw;
}

class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.name,
    this.artist = '',
    this.album = '',
    this.cover = '',
    this.source = '',
    this.status = 'waiting',
    this.error = '',
    this.path = '',
    this.lyricPath = '',
    this.coverPath = '',
    this.total = 0,
    this.received = 0,
    this.repairing = false,
    this.songKey = '',
    this.fallback = false,
    this.actualSource = '',
    this.actualName = '',
    this.actualArtist = '',
    this.actualExt = '',
    this.actualBitrate = 0,
    this.lossless = false,
    this.preview = false,
    this.reused = false,
    this.createdAt,
    this.updatedAt,
    this.finishedAt,
    this.partial = '',
    this.dir = '',
    this.minBitrate = 0,
    this.preferLossless = false,
    this.profile = '',
    this.requestedFormat = '',
    this.chosenTier = '',
    this.chosenTierLabel = '',
    this.sourceFormat = '',
    this.outputFormat = '',
    this.downgraded = false,
    this.upgraded = false,
    this.transcodeNeeded = false,
    this.fallbackSteps = const [],
    this.qualityReason = '',
    this.song,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String artist;
  final String album;
  final String cover;
  final String source;
  final String status;
  final String error;
  final String path;
  final String lyricPath;
  final String coverPath;
  final int total;
  final int received;

  /// `source\0id` of the track this task belongs to, so the UI can match a
  /// task against a song without relying on the display title.
  final String songKey;

  /// True while the backend is fetching missing lyrics/cover for this task.
  final bool repairing;

  /// Set when the requested source could not provide audio and the core used
  /// a strictly matched track from another source instead.
  final bool fallback;
  final String actualSource;
  final String actualName;
  final String actualArtist;
  final String actualExt;
  final int actualBitrate;
  final bool lossless;
  final bool preview;
  final bool reused;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? finishedAt;
  final String partial;
  final String dir;
  final int minBitrate;
  final bool preferLossless;
  final String profile;
  final String requestedFormat;
  final String chosenTier;
  final String chosenTierLabel;
  final String sourceFormat;
  final String outputFormat;
  final bool downgraded;
  final bool upgraded;
  final bool transcodeNeeded;
  final List<String> fallbackSteps;
  final String qualityReason;

  /// Full song object the task belongs to, when the core included it.
  final Song? song;
  final Map<String, dynamic> raw;

  double get progress => total > 0 ? (received / total).clamp(0.0, 1.0) : 0;

  factory DownloadTask.fromJson(Map<String, dynamic> json) => DownloadTask(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    artist: '${json['artist'] ?? ''}',
    album: '${json['album'] ?? ''}',
    cover: '${json['cover'] ?? ''}',
    source: '${json['source'] ?? ''}',
    status: '${json['status'] ?? 'waiting'}',
    error: '${json['error'] ?? ''}',
    path: '${json['path'] ?? ''}',
    lyricPath: '${json['lyricPath'] ?? ''}',
    coverPath: '${json['coverPath'] ?? ''}',
    total: (json['total'] as num?)?.toInt() ?? 0,
    received: (json['received'] as num?)?.toInt() ?? 0,
    repairing: json['repairing'] == true,
    fallback: json['fallback'] == true,
    actualSource: '${json['actualSource'] ?? ''}',
    actualName: '${json['actualName'] ?? ''}',
    actualArtist: '${json['actualArtist'] ?? ''}',
    actualExt: '${json['actualExt'] ?? ''}',
    actualBitrate: (json['actualBitrate'] as num?)?.toInt() ?? 0,
    lossless: json['lossless'] == true,
    preview: json['preview'] == true,
    reused: json['reused'] == true,
    createdAt: DateTime.tryParse('${json['createdAt'] ?? ''}')?.toLocal(),
    updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}')?.toLocal(),
    finishedAt: DateTime.tryParse('${json['finishedAt'] ?? ''}')?.toLocal(),
    partial: '${json['partial'] ?? ''}',
    dir: '${json['dir'] ?? ''}',
    minBitrate: (json['minBitrate'] as num?)?.toInt() ?? 0,
    preferLossless: json['preferLossless'] == true,
    profile: '${json['profile'] ?? ''}',
    requestedFormat: parseAudioFormat('${json['requestedFormat'] ?? ''}'),
    chosenTier: '${json['chosenTier'] ?? ''}',
    chosenTierLabel: '${json['chosenTierLabel'] ?? ''}',
    sourceFormat: parseAudioFormat('${json['sourceFormat'] ?? ''}'),
    outputFormat: parseAudioFormat('${json['outputFormat'] ?? ''}'),
    downgraded: json['downgraded'] == true,
    upgraded: json['upgraded'] == true,
    transcodeNeeded: json['transcodeNeeded'] == true,
    fallbackSteps: (json['fallbackSteps'] as List? ?? const [])
        .map((e) => '$e')
        .toList(),
    qualityReason: '${json['qualityReason'] ?? ''}',
    song: json['song'] is Map
        ? Song.fromJson((json['song'] as Map).cast<String, dynamic>())
        : null,
    songKey: () {
      final song = json['song'];
      if (song is! Map) return '';
      return '${song['source'] ?? ''}\u0000${song['id'] ?? ''}';
    }(),
    raw: Map<String, dynamic>.from(json),
  );
}

/// Loudness normalisation mode used by the player. Unknown values from an older
/// core fall back to `off` so the settings page always has a valid segment.
String parseLoudnessMode(Object? raw) {
  if (raw is! String) return 'track';
  return switch (raw) {
    'off' || 'track' || 'queue' || 'album' => raw,
    _ => 'off',
  };
}

class AppSettings {
  const AppSettings({
    this.downloadDir = '',
    this.filenameTemplate = '{artist} - {name}',
    this.defaultSearch = const [],
    this.enabledSources = const [],
    this.themeMode = 'system',
    this.embedLyrics = true,
    this.exportAssetsToSongFolder = false,
    this.assetCacheDir = '',
    this.loudnessMode = 'off',
    this.loudnessTarget = -14,
    this.preferredQuality = 'best',
    this.downloadProfile = 'best',
    this.downloadTier = '',
    this.preferredFormat = '',
    this.playbackQuality = 'best',
    this.musicDirs = const [],
    this.raw = const {},
  });

  final String downloadDir;
  final String filenameTemplate;
  final List<String> defaultSearch;
  final String themeMode;
  final Map<String, dynamic> raw;

  /// Platforms the user keeps switched on. Everything that picks a source —
  /// home charts, playlist shelves, search, downloads — reads this list, so a
  /// platform that cannot be reached from here (Spotify, JOOX, …) never shows
  /// up as a dead chip. Empty means "the core's default set".
  final List<String> enabledSources;

  /// Whether downloaded lyrics/cover art are fetched and cached at all.
  final bool embedLyrics;

  /// Whether cached assets are also written next to the audio for other
  /// players. Off by default so the music folder stays audio-only.
  final bool exportAssetsToSongFolder;

  /// Where the app keeps lyrics/covers. Empty means the backend default under
  /// its own data directory.
  final String assetCacheDir;

  /// Loudness normalisation: `off`, `track`, `queue` or `album`.
  final String loudnessMode;

  /// Target integrated loudness for normalisation, in LUFS (-18..-12).
  final double loudnessTarget;

  /// Legacy download quality alias (`best`/`high`/`lossless`); kept in sync
  /// by the core and migrated from old settings.
  final String preferredQuality;

  /// Product quality profile for downloads: compact, standard, high, lossless
  /// or best. Independent from playback quality where the source allows it.
  final String downloadProfile;

  /// Remembered exact source tier (for example `ultra` or `lossless`), chosen
  /// from the per-song download version sheet. Empty keeps [downloadProfile]
  /// and [preferredFormat]; a pinned tier carries its own container format.
  final String downloadTier;

  /// Optional target format preference (for example `mp3`), or empty for any.
  final String preferredFormat;

  /// Playback stream quality profile: compact, standard, high, lossless or best.
  final String playbackQuality;

  /// Extra folders the local library scans besides the system Music folder.
  /// Desktop users keep their library anywhere; each entry must exist at scan
  /// time and pass the backend's root validation.
  final List<String> musicDirs;

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    downloadDir: '${json['downloadDir'] ?? ''}',
    filenameTemplate: '${json['filenameTemplate'] ?? '{artist} - {name}'}',
    defaultSearch: (json['defaultSearchSources'] as List? ?? const [])
        .map((e) => '$e')
        .toList(),
    enabledSources: (json['enabledSources'] as List? ?? const [])
        .map((e) => '$e')
        .toList(),
    themeMode: '${json['themeMode'] ?? 'system'}',
    embedLyrics: json['embedLyrics'] != false,
    exportAssetsToSongFolder: json['exportAssetsToSongFolder'] == true,
    assetCacheDir: '${json['assetCacheDir'] ?? ''}',
    preferredQuality: parsePreferredQuality(json['preferredQuality']),
    downloadProfile: parseQualityProfile(
      json['downloadProfile'] ?? json['preferredQuality'],
    ),
    downloadTier: parseDownloadTier(json['downloadTier']),
    preferredFormat: parseAudioFormat('${json['preferredFormat'] ?? ''}'),
    playbackQuality: parseQualityProfile(json['playbackQuality'] ?? 'best'),
    loudnessMode: parseLoudnessMode(json['loudnessMode']),
    loudnessTarget: ((json['loudnessTargetLufs'] as num?)?.toDouble() ?? -14)
        .clamp(-18.0, -12.0)
        .toDouble(),
    musicDirs: (json['musicDirs'] as List? ?? const [])
        .map((e) => '$e')
        .toList(),
    raw: Map<String, dynamic>.from(json),
  );
}

/// `best` | `high` | `lossless`; anything unrecognised falls back to `best`.
String parsePreferredQuality(Object? raw) {
  final value = '$raw'.trim().toLowerCase();
  if (value == 'high' || value == '320' || value == '320k') return 'high';
  if (value == 'lossless' || value == 'flac' || value == 'sq') {
    return 'lossless';
  }
  return 'best';
}

/// Product quality profile: compact, standard, high, lossless or best.
/// Accepts the legacy preferredQuality aliases while migrating old settings.
String parseQualityProfile(Object? raw) {
  final value = '$raw'.trim().toLowerCase();
  switch (value) {
    case 'compact':
    case 'small':
    case 'low':
      return 'compact';
    case 'standard':
    case 'normal':
    case 'medium':
      return 'standard';
    case 'high':
    case 'hq':
    case '320':
    case '320k':
      return 'high';
    case 'lossless':
    case 'flac':
    case 'sq':
      return 'lossless';
    default:
      return 'best';
  }
}

String parseAudioFormat(Object? raw) {
  final value = '${raw ?? ''}'.trim().toLowerCase().replaceFirst('.', '');
  switch (value) {
    case 'mpeg':
      return 'mp3';
    case 'mp4':
      return 'm4a';
    case 'vorbis':
    case 'oga':
      return 'ogg';
    case 'wave':
      return 'wav';
    case 'mp3':
    case 'm4a':
    case 'aac':
    case 'ogg':
    case 'opus':
    case 'wma':
    case 'flac':
    case 'wav':
    case 'ape':
    case 'alac':
    case 'aiff':
      return value;
    default:
      return '';
  }
}

/// Exact source tiers remembered as the user's preferred download version.
const kDownloadTierIds = [
  'master',
  'atmos_51',
  'atmos',
  'spatial',
  'hires',
  'vivid',
  'ultra',
  'lossless',
  'high',
  'higher',
  'standard',
  'low',
];

/// Canonical source tier value, or empty when [raw] is blank or unrecognised.
String parseDownloadTier(Object? raw) {
  final value = '$raw'.trim().toLowerCase();
  return kDownloadTierIds.contains(value) ? value : '';
}

String downloadTierLabel(String tier) => switch (tier) {
  'master' => '母带',
  'atmos_51' => '全景声 5.1',
  'atmos' => '全景声',
  'spatial' => '空间音频',
  'hires' => 'Hi-Res',
  'vivid' => '臻音全景声',
  'ultra' => '超高品质',
  'lossless' => '无损',
  'high' => '高品质',
  'higher' => '较高品质',
  'standard' => '标准',
  'low' => '低品质',
  _ => tier,
};

String qualityProfileLabel(String profile) => switch (profile) {
  'compact' => '紧凑',
  'standard' => '标准',
  'high' => '高品质',
  'lossless' => '无损',
  _ => '自动（音源）',
};

String qualityProfileSummary(String profile) => switch (profile) {
  'compact' => '最小体积（约 64-128 kbps），适合存储紧张',
  'standard' => '均衡音质（约 128-192 kbps）',
  'high' => '高品质（约 256-320 kbps）',
  'lossless' => 'FLAC/WAV/ALAC，无无损时降级为高码率有损',
  _ => '按音源默认：优先无损与最高码率',
};

/// One selectable quality tier reported by GET /api/v1/qualities.
class SourceQualityTier {
  const SourceQualityTier({
    required this.value,
    this.label = '',
    this.format = '',
    this.bitrate = 0,
    this.vip = false,
    this.available = true,
    this.raw = const {},
  });

  final String value;
  final String label;
  final String format;
  final int bitrate;
  final bool vip;
  final bool available;
  final Map<String, dynamic> raw;

  factory SourceQualityTier.fromJson(Map<String, dynamic> json) =>
      SourceQualityTier(
        value: '${json['value'] ?? ''}',
        label: '${json['label'] ?? ''}',
        format: parseAudioFormat('${json['format'] ?? ''}'),
        bitrate: (json['bitrate'] as num?)?.toInt() ?? 0,
        vip: json['vip'] == true,
        available: json['available'] != false,
        raw: Map<String, dynamic>.from(json),
      );
}

/// Runtime quality capability / entitlement report for one source.
class SourceQualityReport {
  const SourceQualityReport({
    required this.source,
    this.name = '',
    this.status = 'unavailable',
    this.supported = false,
    this.previewOnly = false,
    this.loginRequired = false,
    this.vipGated = false,
    this.tiers = const [],
    this.hint = '',
    this.error = '',
    this.raw = const {},
  });

  final String source;
  final String name;
  final String status;
  final bool supported;
  final bool previewOnly;
  final bool loginRequired;
  final bool vipGated;
  final List<SourceQualityTier> tiers;
  final String hint;
  final String error;
  final Map<String, dynamic> raw;

  bool get available => status == 'available' && tiers.isNotEmpty;

  factory SourceQualityReport.fromJson(Map<String, dynamic> json) =>
      SourceQualityReport(
        source: '${json['source'] ?? ''}',
        name: '${json['name'] ?? ''}',
        status: '${json['status'] ?? 'unavailable'}',
        supported: json['supported'] == true,
        previewOnly: json['previewOnly'] == true,
        loginRequired: json['loginRequired'] == true,
        vipGated: json['vipGated'] == true,
        tiers: (json['tiers'] as List? ?? const [])
            .map(
              (e) => SourceQualityTier.fromJson(
                (e as Map).cast<String, dynamic>(),
              ),
            )
            .toList(),
        hint: '${json['hint'] ?? ''}',
        error: '${json['error'] ?? ''}',
        raw: Map<String, dynamic>.from(json),
      );
}

/// One row of the core's play history: which song started, and when.
@immutable
class PlayHistoryEntry {
  const PlayHistoryEntry({
    required this.song,
    required this.playedAt,
    this.raw = const {},
  });

  final Song song;
  final DateTime playedAt;
  final Map<String, dynamic> raw;

  factory PlayHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawSong = json["song"];
    return PlayHistoryEntry(
      song: rawSong is Map
          ? Song.fromJson(rawSong.cast<String, dynamic>())
          : const Song(id: "", name: "未知曲目", artist: ""),
      playedAt:
          DateTime.tryParse("${json["playedAt"] ?? ""}")?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// Aggregated play count for one song.
@immutable
class HistoryStat {
  const HistoryStat({
    required this.name,
    required this.artist,
    this.source = "",
    this.playCount = 0,
    required this.lastPlayedAt,
    this.song,
    this.raw = const {},
  });

  final String name;
  final String artist;
  final String source;
  final int playCount;
  final DateTime lastPlayedAt;

  /// Full song object of the most recent play; lets the ranked list be queued
  /// directly. Null on histories recorded before this field existed.
  final Song? song;
  final Map<String, dynamic> raw;

  String get key => "$source:$name:$artist";

  factory HistoryStat.fromJson(Map<String, dynamic> json) => HistoryStat(
    name: "${json["name"] ?? "未知曲目"}",
    artist: "${json["artist"] ?? ""}",
    source: "${json["source"] ?? ""}",
    playCount: (json["playCount"] as num?)?.toInt() ?? 0,
    lastPlayedAt:
        DateTime.tryParse("${json["lastPlayedAt"] ?? ""}")?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0),
    song: json["song"] is Map
        ? Song.fromJson((json["song"] as Map).cast<String, dynamic>())
        : null,
    raw: Map<String, dynamic>.from(json),
  );
}

/// Totals behind the listening statistics view.
@immutable
class PlaybackStats {
  const PlaybackStats({
    this.totalPlays = 0,
    this.uniqueSongs = 0,
    this.top = const [],
    this.raw = const {},
  });

  final int totalPlays;
  final int uniqueSongs;
  final List<HistoryStat> top;
  final Map<String, dynamic> raw;

  factory PlaybackStats.fromJson(Map<String, dynamic> json) => PlaybackStats(
    totalPlays: (json["totalPlays"] as num?)?.toInt() ?? 0,
    uniqueSongs: (json["uniqueSongs"] as num?)?.toInt() ?? 0,
    top: (json["top"] as List? ?? const [])
        .map((e) => HistoryStat.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    raw: Map<String, dynamic>.from(json),
  );
}

/// Result of exporting a song list as an extended M3U playlist.
class M3UExport {
  const M3UExport({
    required this.path,
    required this.dir,
    required this.written,
    required this.skipped,
  });

  /// Absolute path of the written `.m3u8` file.
  final String path;

  /// Directory holding the export, used by the "open folder" action.
  final String dir;

  /// Songs actually written.
  final int written;

  /// Songs dropped because they had no file path or link.
  final int skipped;
}

/// One file inside a duplicate group.
@immutable
class DuplicateFile {
  const DuplicateFile({
    required this.path,
    required this.fileName,
    required this.ext,
    required this.size,
    required this.lossless,
    required this.keep,
  });

  final String path;
  final String fileName;
  final String ext;
  final int size;
  final bool lossless;

  /// The copy the core would retain on its own (lossless first, then bigger).
  final bool keep;

  factory DuplicateFile.fromJson(Map<String, dynamic> json) => DuplicateFile(
    path: json["path"] as String? ?? "",
    fileName: json["fileName"] as String? ?? "",
    ext: json["ext"] as String? ?? "",
    size: (json["size"] as num?)?.toInt() ?? 0,
    lossless: json["lossless"] as bool? ?? false,
    keep: json["keep"] as bool? ?? false,
  );
}

/// Local files that share one artist + title, grouped by the core.
@immutable
class DuplicateGroup {
  const DuplicateGroup({
    required this.key,
    required this.artist,
    required this.name,
    required this.files,
    required this.keepPath,
  });

  final String key;
  final String artist;
  final String name;
  final List<DuplicateFile> files;

  /// The copy kept by default.
  final String keepPath;

  /// Bytes that would come back if every extra copy were quarantined.
  int get reclaimBytes => files
      .where((file) => file.path != keepPath)
      .fold(0, (sum, file) => sum + file.size);

  factory DuplicateGroup.fromJson(Map<String, dynamic> json) => DuplicateGroup(
    key: json["key"] as String? ?? "",
    artist: json["artist"] as String? ?? "",
    name: json["name"] as String? ?? "",
    keepPath: json["keepPath"] as String? ?? "",
    files: (json["files"] as List? ?? const [])
        .map((e) => DuplicateFile.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
  );
}

/// Outcome of quarantining local files (`*.trash` rename, never a delete).
@immutable
class TrashOutcome {
  const TrashOutcome({
    required this.applied,
    required this.moved,
    required this.skipped,
  });

  final bool applied;
  final List<String> moved;

  /// `path: reason` pairs for files the core refused to touch.
  final List<String> skipped;

  factory TrashOutcome.fromJson(Map<String, dynamic> json) => TrashOutcome(
    applied: json["applied"] as bool? ?? false,
    moved: [
      for (final path in (json["moved"] as List? ?? const [])) path as String,
    ],
    skipped: [
      for (final item in (json["skipped"] as List? ?? const []))
        if (item is Map) "${item["path"]}: ${item["reason"]}",
    ],
  );
}

/// Result of reading an existing playlist file and matching it to the library.
class M3UImport {
  const M3UImport({
    required this.name,
    required this.total,
    required this.matched,
    required this.missing,
    required this.online,
  });

  /// Playlist name derived from the file name unless the caller overrode it.
  final String name;

  /// Entries read from the file, including the ones that could not be matched.
  final int total;

  /// Library songs the playlist pointed at, in playlist order.
  final List<Song> matched;

  /// Entries whose file is not in the library, as written in the playlist.
  final List<String> missing;

  /// Entries that are online links rather than local files.
  final int online;
}
