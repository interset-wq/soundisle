import 'package:flutter/foundation.dart';

/// Static capability matrix for one provider, derived in the core from the
/// pinned `music-lib` provider implementation. This describes what the
/// provider implements; runtime health/credentials live on [SourceStatus].
@immutable
class SourceCapabilities {
  const SourceCapabilities({
    this.searchSong = false,
    this.searchPlaylist = false,
    this.searchAlbum = false,
    this.playlist = false,
    this.album = false,
    this.parseLink = false,
    this.topLists = false,
    this.topListSongs = false,
    this.hotSongs = false,
    this.categories = false,
    this.categoryPlaylists = false,
    this.recommend = false,
    this.userPlaylists = false,
    this.qrLogin = false,
    this.lyrics = false,
    this.qualityTiers = false,
    this.login = false,
  });

  final bool searchSong;
  final bool searchPlaylist;
  final bool searchAlbum;
  final bool playlist;
  final bool album;
  final bool parseLink;
  final bool topLists;
  final bool topListSongs;
  final bool hotSongs;
  final bool categories;
  final bool categoryPlaylists;
  final bool recommend;
  final bool userPlaylists;
  final bool qrLogin;
  final bool lyrics;
  final bool qualityTiers;
  final bool login;

  /// Search feature name for one of the UI tabs (`song`, `playlist`, `album`).
  bool searchFor(String type) => switch (type) {
    'playlist' => searchPlaylist,
    'album' => searchAlbum,
    _ => searchSong,
  };

  /// Stable feature key support matching the backend `supports` names.
  bool supports(String feature) => switch (feature.trim().toLowerCase()) {
    'search_song' || 'song' => searchSong,
    'search_playlist' => searchPlaylist,
    'search_album' => searchAlbum,
    'search' => searchSong,
    'playlist' => playlist,
    'album' => album,
    'parse_link' => parseLink,
    'toplists' => topLists,
    'toplist_songs' => topListSongs,
    'hot_songs' => hotSongs,
    'categories' => categories,
    'category_playlists' => categoryPlaylists,
    'recommend' => recommend,
    'user_playlists' => userPlaylists,
    'qr_login' => qrLogin,
    'lyrics' => lyrics,
    'quality_tiers' => qualityTiers,
    'login' => login,
    _ => false,
  };

  factory SourceCapabilities.fromJson(Map<String, dynamic> json) {
    bool flag(String key, String legacy, bool fallback) {
      if (json.containsKey(key)) return json[key] == true;
      if (json.containsKey(legacy)) return json[legacy] == true;
      return fallback;
    }

    final search = json['search'] == true;
    final playlist = json['playlist'] == true;
    final album = json['album'] == true;
    final topList = json['topList'] == true;
    final category = json['category'] == true;
    final recommend = json['recommend'] == true;
    final userPlaylist = json['userPlaylist'] == true;
    final qrLogin = json['qrLogin'] == true;
    return SourceCapabilities(
      searchSong: flag('searchSong', 'search', search),
      searchPlaylist: flag('searchPlaylist', 'search', search),
      searchAlbum: flag('searchAlbum', 'search', search),
      playlist: playlist,
      album: album,
      parseLink: json['parseLink'] == true,
      topLists: flag('topLists', 'topList', topList),
      topListSongs: flag('topListSongs', 'topList', topList),
      hotSongs: json['hotSongs'] == true,
      categories: flag('categories', 'category', category),
      categoryPlaylists: flag('categoryPlaylists', 'category', category),
      recommend: recommend,
      userPlaylists: userPlaylist,
      qrLogin: qrLogin,
      lyrics: flag('lyrics', 'search', false),
      qualityTiers: flag('qualityTiers', 'search', false),
      login: json['login'] == true || qrLogin || json['cookieLogin'] == true,
    );
  }
}

class SourceInfo {
  const SourceInfo({
    required this.id,
    required this.name,
    this.search = false,
    this.playlist = false,
    this.album = false,
    this.topList = false,
    this.category = false,
    this.recommend = false,
    this.userPlaylist = false,
    this.qrLogin = false,
    this.note = '',
    this.raw = const {},
    this.detailed,
    this.qrLoginTypes = const [],
    this.cookieLogin = false,
    this.needsConfig = false,
    this.previewOnly = false,
    this.credentialHint = '',
    this.caveats = const [],
    this.qualitySummary = '',
  });

  final String id;
  final String name;
  final bool search;
  final bool playlist;
  final bool album;
  final bool topList;
  final bool category;
  final bool recommend;
  final bool userPlaylist;
  final bool qrLogin;
  final String note;
  final Map<String, dynamic> raw;

  /// Detailed static capability matrix when provided by `/api/v1/sources`.
  final SourceCapabilities? detailed;
  final List<String> qrLoginTypes;
  final bool cookieLogin;
  final bool needsConfig;
  final bool previewOnly;
  final String credentialHint;
  final List<String> caveats;
  final String qualitySummary;

  /// Backwards-compatible fallback for tests/hand-built sources that only set
  /// the old coarse booleans.
  SourceCapabilities get capabilities =>
      detailed ??
      SourceCapabilities(
        searchSong: search,
        searchPlaylist: search,
        searchAlbum: search,
        playlist: playlist,
        album: album,
        topLists: topList,
        topListSongs: topList,
        categories: category,
        categoryPlaylists: category,
        recommend: recommend,
        userPlaylists: userPlaylist,
        qrLogin: qrLogin,
        lyrics: search,
        qualityTiers: search,
        login: qrLogin || cookieLogin,
      );

  bool supports(String feature) => capabilities.supports(feature);
  bool searchFor(String type) => capabilities.searchFor(type);
  bool get searchSong => capabilities.searchSong;
  bool get searchPlaylist => capabilities.searchPlaylist;
  bool get searchAlbum => capabilities.searchAlbum;
  bool get parseLink => capabilities.parseLink;
  bool get topLists => capabilities.topLists;
  bool get topListSongs => capabilities.topListSongs;
  bool get hotSongs => capabilities.hotSongs;
  bool get categories => capabilities.categories;
  bool get categoryPlaylists => capabilities.categoryPlaylists;
  bool get userPlaylists => capabilities.userPlaylists;
  bool get lyrics => capabilities.lyrics;
  bool get qualityTiers => capabilities.qualityTiers;
  bool get loginSupported => capabilities.login;

  /// Compact one-line capability summary for settings rows.
  String get capabilitySummary {
    final caps = capabilities;
    final features = <String>[
      if (caps.searchSong) '搜索',
      if (caps.topLists || caps.topListSongs) '榜单',
      if (caps.hotSongs) '热门',
      if (caps.playlist) '歌单',
      if (caps.album) '专辑',
      if (caps.categories || caps.categoryPlaylists) '分类',
      if (caps.recommend) '推荐',
      if (caps.userPlaylists) '个人歌单',
      if (caps.lyrics) '歌词',
      if (caps.parseLink) '链接',
    ];
    if (features.isEmpty) return '仅基础元数据';
    return [
      previewOnly ? '仅试听' : '',
      ...features,
    ].where((e) => e.isNotEmpty).join(' · ');
  }

  factory SourceInfo.fromJson(Map<String, dynamic> json) => SourceInfo(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    search: json['search'] == true,
    playlist: json['playlist'] == true,
    album: json['album'] == true,
    topList: json['topList'] == true,
    category: json['category'] == true,
    recommend: json['recommend'] == true,
    userPlaylist: json['userPlaylist'] == true,
    qrLogin: json['qrLogin'] == true,
    note: '${json['note'] ?? ''}',
    raw: Map<String, dynamic>.from(json),
    detailed: SourceCapabilities.fromJson(json),
    qrLoginTypes: [
      for (final value in (json['qrLoginTypes'] as List? ?? const [])) '$value',
    ],
    cookieLogin: json['cookieLogin'] == true,
    needsConfig: json['needsConfig'] == true,
    previewOnly: json['previewOnly'] == true,
    credentialHint: '${json['credentialHint'] ?? ''}',
    caveats: [
      for (final value in (json['caveats'] as List? ?? const [])) '$value',
    ],
    qualitySummary: '${json['qualitySummary'] ?? ''}',
  );
}

/// Runtime source availability, credentials and recent failures reported by
/// `/api/v1/sources/status`. Transient failures never rewrite static capabilities.
class SourceStatus {
  const SourceStatus({
    required this.source,
    this.name = '',
    this.status = 'ready',
    this.needsLogin = false,
    this.needsConfig = false,
    this.previewOnly = false,
    this.cookieConfigured = false,
    this.credentialHint = '',
    this.caveats = const [],
    this.lastError = '',
    this.lastErrorKind = '',
    this.probedAt = '',
    this.qualitySummary = '',
    this.capabilities = const SourceCapabilities(),
    this.raw = const {},
  });

  final String source;
  final String name;
  final String status;
  final bool needsLogin;
  final bool needsConfig;
  final bool previewOnly;
  final bool cookieConfigured;
  final String credentialHint;
  final List<String> caveats;
  final String lastError;
  final String lastErrorKind;
  final String probedAt;
  final String qualitySummary;
  final SourceCapabilities capabilities;
  final Map<String, dynamic> raw;

  bool get degraded => status == 'degraded';
  bool get needsAttention =>
      status == 'needs_login' || status == 'needs_config' || degraded;

  factory SourceStatus.fromJson(Map<String, dynamic> json) => SourceStatus(
    source: '${json['source'] ?? ''}',
    name: '${json['name'] ?? ''}',
    status: '${json['status'] ?? 'ready'}',
    needsLogin: json['needsLogin'] == true,
    needsConfig: json['needsConfig'] == true,
    previewOnly: json['previewOnly'] == true,
    cookieConfigured: json['cookieConfigured'] == true,
    credentialHint: '${json['credentialHint'] ?? ''}',
    caveats: [
      for (final value in (json['caveats'] as List? ?? const [])) '$value',
    ],
    lastError: '${json['lastError'] ?? ''}',
    lastErrorKind: '${json['lastErrorKind'] ?? ''}',
    probedAt: '${json['probedAt'] ?? ''}',
    qualitySummary: '${json['qualitySummary'] ?? ''}',
    capabilities: SourceCapabilities.fromJson(
      (json['capabilities'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    raw: Map<String, dynamic>.from(json),
  );
}
