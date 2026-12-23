import 'dart:convert';

import 'package:http/http.dart' as http;

import 'backup_models.dart';
import 'export_models.dart';
import 'history_models.dart';
import 'models.dart';
import 'tool_models.dart';

class ApiException implements Exception {
  ApiException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => message;
}

class PlayInfo {
  const PlayInfo({
    required this.url,
    this.ext = '',
    this.preview = false,
    this.fallbackSource = '',
    this.fallbackName = '',
    this.fallbackArtist = '',
    this.fallbackCover = '',
    this.source = '',
    this.expiresIn = 0,
    this.raw = const {},
  });

  final String url;
  final String ext;
  final bool preview;

  /// Set when the requested platform could not serve the track and another
  /// platform was used automatically.
  final String fallbackSource;
  final String fallbackName;
  final String fallbackArtist;
  final String fallbackCover;
  final String source;
  final int expiresIn;
  final Map<String, dynamic> raw;

  bool get fallback => fallbackSource.isNotEmpty;
}

/// One event from the core stream. Only the type and its data are needed by the
/// app-side sync loop.
class CoreEvent {
  const CoreEvent({required this.type, this.data = const {}});

  final String type;
  final Map<String, dynamic> data;
}

class QrSession {
  const QrSession({
    required this.key,
    this.source = '',
    this.imageUrl = '',
    this.url = '',
    this.state = '',
    this.expiresAt,
    this.extra = const {},
    this.raw = const {},
  });

  final String key;
  final String source;
  final String imageUrl;
  final String url;
  final String state;

  /// When the QR code stops working, in local time. Null when the platform
  /// does not report an expiry.
  final DateTime? expiresAt;
  final Map<String, String> extra;
  final Map<String, dynamic> raw;
}

class QrStatus {
  const QrStatus({
    required this.status,
    this.source = '',
    this.key = '',
    this.message = '',
    this.cookie = '',
    this.cookies = const {},
    this.extra = const {},
    this.raw = const {},
  });

  final String status;
  final String source;
  final String key;
  final String message;
  final String cookie;
  final Map<String, String> cookies;
  final Map<String, String> extra;
  final Map<String, dynamic> raw;

  bool get success => status == 'success';
  bool get terminal => success || status == 'expired' || status == 'failed';
}

class ApiClient {
  ApiClient({required this.baseUrl, required this.token, http.Client? client})
    : _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _client;
  String _coverToken = '';

  Map<String, String> get _headers => {
    'X-Music-Token': token,
    'Accept': 'application/json',
  };

  /// Loads the read-only credential used in cover URLs. MPRIS and Android
  /// media metadata expose those URLs, so they must never contain the main
  /// control token. Failure is non-fatal: covers keep using the main token
  /// inside the app.
  Future<void> ensureCoverToken() async {
    if (_coverToken.isNotEmpty) return;
    try {
      final json =
          await _request('GET', '/api/v1/cover/token') as Map<String, dynamic>;
      _coverToken = '${json['token'] ?? ''}';
    } catch (_) {
      // Keep the app usable even if the core is older or temporarily busy.
    }
  }

  String get _coverCredential => _coverToken.isEmpty ? token : _coverToken;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final values = <String, String>{};
    query?.forEach((key, value) {
      if (value == null) return;
      if (value is Iterable) {
        if (value.isEmpty) return;
        values[key] = value.map((e) => '$e').join(',');
      } else {
        values[key] = '$value';
      }
    });
    return Uri.parse('$baseUrl$path')
        .replace(queryParameters: values.isEmpty ? null : values);
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final uri = _uri(path, query);
    late http.Response response;
    try {
      switch (method) {
        case 'POST':
          response = await _client
              .post(
                uri,
                headers: {..._headers, 'Content-Type': 'application/json'},
                body: jsonEncode(body),
              )
              .timeout(timeout);
        case 'PUT':
          response = await _client
              .put(
                uri,
                headers: {..._headers, 'Content-Type': 'application/json'},
                body: jsonEncode(body),
              )
              .timeout(timeout);
        case 'PATCH':
          response = await _client
              .patch(
                uri,
                headers: {..._headers, 'Content-Type': 'application/json'},
                body: jsonEncode(body),
              )
              .timeout(timeout);
        case 'DELETE':
          response = await _client
              .delete(uri, headers: _headers)
              .timeout(timeout);
        default:
          response = await _client.get(uri, headers: _headers).timeout(timeout);
      }
    } catch (error) {
      throw ApiException(0, '无法连接音乐核心：$error');
    }
    final text = utf8.decode(response.bodyBytes);
    dynamic decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        decoded = null;
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = '请求失败 (${response.statusCode})';
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is String && error.trim().isNotEmpty) {
          message = error;
        } else if (error is Map) {
          final primary = '${error['message'] ?? error['code'] ?? ''}'.trim();
          if (primary.isNotEmpty) message = primary;
          final hint = '${error['hint'] ?? error['nextAction'] ?? ''}'.trim();
          if (hint.isNotEmpty) message = '$message\n$hint';
        }
      }
      throw ApiException(response.statusCode, message);
    }
    return decoded;
  }

  Future<({List<SourceInfo> sources, List<String> defaults})>
  fetchSources() async {
    final json =
        await _request('GET', '/api/v1/sources') as Map<String, dynamic>;
    final sources = (json['sources'] as List? ?? const [])
        .map((e) => SourceInfo.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    final defaults = (json['defaults'] as List? ?? const [])
        .map((e) => '$e')
        .toList();
    return (sources: sources, defaults: defaults);
  }

  Future<List<SourceStatus>> fetchSourceStatuses({
    List<String> sources = const [],
    bool probe = false,
    bool refresh = false,
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/sources/status',
      query: {
        'sources': sources,
        if (probe) 'probe': '1',
        if (refresh) 'refresh': '1',
      },
      timeout: const Duration(seconds: 45),
    ) as Map<String, dynamic>;
    var rows = (json['sources'] as List? ?? const [])
        .map((e) => SourceStatus.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    if (rows.isEmpty && json['status'] is String && json['source'] is String) {
      rows = [SourceStatus.fromJson(json)];
    }
    return rows;
  }

  Future<Map<String, dynamic>> health() async {
    final json =
        await _request('GET', '/api/v1/health') as Map<String, dynamic>;
    return json;
  }

  Future<AppSettings> fetchSettings() async {
    final json =
        await _request('GET', '/api/v1/settings') as Map<String, dynamic>;
    return AppSettings.fromJson(json);
  }

  Future<AppSettings> updateSettings(Map<String, dynamic> patch) async {
    final json = await _request(
      'PUT',
      '/api/v1/settings',
      body: patch,
    ) as Map<String, dynamic>;
    return AppSettings.fromJson(json);
  }

  Future<SearchResponse> search({
    required String query,
    required String type,
    required List<String> sources,
    int limit = 30,
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/search',
      query: {'q': query, 'type': type, 'sources': sources, 'limit': limit},
      timeout: const Duration(seconds: 40),
    ) as Map<String, dynamic>;
    return SearchResponse.fromJson(json);
  }

  Future<DetailResponse> playlist(String source, String id) async {
    final json = await _request(
      'GET',
      '/api/v1/playlist',
      query: {'source': source, 'id': id},
    ) as Map<String, dynamic>;
    return DetailResponse.fromJson(json, fallbackSource: source);
  }

  Future<DetailResponse> album(String source, String id) async {
    final json = await _request(
      'GET',
      '/api/v1/album',
      query: {'source': source, 'id': id},
    ) as Map<String, dynamic>;
    return DetailResponse.fromJson(json, fallbackSource: source);
  }

  Future<DetailResponse> parseLink(String link) async {
    final json = await _request(
      'GET',
      '/api/v1/parse',
      query: {'url': link},
      timeout: const Duration(seconds: 60),
    ) as Map<String, dynamic>;
    return DetailResponse.fromJson(json);
  }

  Future<List<TopListGroup>> topLists({List<String> sources = const []}) async {
    final json = await _request(
      'GET',
      '/api/v1/toplists',
      query: {'sources': sources},
      timeout: const Duration(seconds: 45),
    ) as Map<String, dynamic>;
    return (json['groups'] as List? ?? const [])
        .map((e) => TopListGroup.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<List<CategoryGroup>> categories({
    List<String> sources = const [],
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/categories',
      query: {'sources': sources},
      timeout: const Duration(seconds: 45),
    ) as Map<String, dynamic>;
    return (json['groups'] as List? ?? const [])
        .map((e) => CategoryGroup.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<List<Song>> toplistSongs(String source, String id) async {
    final json = await _request(
      'GET',
      '/api/v1/toplist',
      query: {'source': source, 'id': id},
    ) as Map<String, dynamic>;
    return (json['songs'] as List? ?? const [])
        .map(
          (e) => Song.fromJson(
            (e as Map).cast<String, dynamic>(),
            fallbackSource: source,
          ),
        )
        .toList();
  }

  Future<List<Playlist>> categoryPlaylists(
    String source,
    String id, {
    int page = 1,
    int limit = 30,
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/category',
      query: {'source': source, 'id': id, 'page': page, 'limit': limit},
    ) as Map<String, dynamic>;
    return (json['playlists'] as List? ?? const [])
        .map(
          (e) => Playlist.fromJson(
            (e as Map).cast<String, dynamic>(),
            fallbackSource: source,
          ),
        )
        .toList();
  }

  Future<List<Playlist>> recommend(String source) async {
    final json = await _request(
      'GET',
      '/api/v1/recommend',
      query: {'source': source},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return (json['playlists'] as List? ?? const [])
        .map(
          (e) => Playlist.fromJson(
            (e as Map).cast<String, dynamic>(),
            fallbackSource: source,
          ),
        )
        .toList();
  }

  Future<List<Song>> hotSongs(String source, {int limit = 20}) async {
    final json = await _request(
      'GET',
      '/api/v1/hot',
      query: {'source': source, 'limit': limit},
    ) as Map<String, dynamic>;
    return (json['songs'] as List? ?? const [])
        .map(
          (e) => Song.fromJson(
            (e as Map).cast<String, dynamic>(),
            fallbackSource: source,
          ),
        )
        .toList();
  }

  /// Recent plays recorded by the core, newest first.
  Future<List<PlayHistoryEntry>> history({int limit = 120}) async {
    final json = await _request(
      "GET",
      "/api/v1/history",
      query: {"limit": limit},
    ) as Map<String, dynamic>;
    return (json["history"] as List? ?? const [])
        .map(
          (e) => PlayHistoryEntry.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  /// Play counts, listening time and breakdowns. [days] limits rankings to
  /// the recent N local days (0 = all retained history); [tzOffset] keeps
  /// daily/hourly buckets in the client's timezone.
  Future<PlaybackStats> playbackStats({int days = 0}) async {
    final query = <String, dynamic>{
      'tzOffset': DateTime.now().timeZoneOffset.inMinutes,
      if (days > 0) 'days': days,
    };
    final json = await _request(
      "GET",
      "/api/v1/stats",
      query: query,
    ) as Map<String, dynamic>;
    return PlaybackStats.fromJson(json);
  }

  /// Exports playlists, favorites, portable settings and listening history as
  /// a backup document. Cookies and machine paths are excluded by the core.
  Future<Map<String, dynamic>> exportBackup() async {
    final json = await _request(
      "GET",
      "/api/v1/backup",
      timeout: const Duration(seconds: 60),
    ) as Map<String, dynamic>;
    return json;
  }

  /// Merge-imports a backup document. Existing local data is kept; duplicates
  /// are skipped and counted in the returned summary.
  Future<BackupImportSummary> importBackup(Map<String, dynamic> bundle) async {
    final json = await _request(
      "POST",
      "/api/v1/backup",
      body: bundle,
      timeout: const Duration(seconds: 60),
    ) as Map<String, dynamic>;
    return BackupImportSummary.fromJson(json);
  }

  /// Writes [songs] as an extended M3U playlist inside the core data
  /// directory and returns where it landed.
  Future<M3UExport> exportM3U({
    required String name,
    required List<Song> songs,
  }) async {
    final json = await _request(
      "POST",
      "/api/v1/export/m3u",
      body: {
        "name": name,
        "songs": songs.map((song) => song.toJson()).toList(),
      },
    ) as Map<String, dynamic>;
    return M3UExport(
      path: (json["path"] as String?) ?? '',
      dir: (json["dir"] as String?) ?? '',
      written: (json["written"] as num?)?.toInt() ?? 0,
      skipped: (json["skipped"] as num?)?.toInt() ?? 0,
    );
  }

  /// Reads a playlist on the core machine and returns the library songs it
  /// refers to. Nothing is saved: the caller decides what to do with them.
  Future<M3UImport> importM3U({String? path, String? content}) async {
    final json = await _request(
      "POST",
      "/api/v1/import/m3u",
      body: {"path": ?path, "content": ?content},
    ) as Map<String, dynamic>;
    return M3UImport(
      name: (json["name"] as String?) ?? '',
      total: (json["total"] as num?)?.toInt() ?? 0,
      matched: (json["matched"] as List? ?? const [])
          .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      missing: (json["missing"] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      online: (json["online"] as num?)?.toInt() ?? 0,
    );
  }

  Future<List<Playlist>> userPlaylists(String source) async {
    final json = await _request(
      'GET',
      '/api/v1/user_playlists',
      query: {'source': source},
    ) as Map<String, dynamic>;
    return (json['playlists'] as List? ?? const [])
        .map(
          (e) => Playlist.fromJson(
            (e as Map).cast<String, dynamic>(),
            fallbackSource: source,
          ),
        )
        .toList();
  }

  Future<String> lyric(Song song) async {
    final json = await _request(
      'POST',
      '/api/v1/lyric',
      body: {'song': song.toJson()},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return '${json['lrc'] ?? ''}';
  }

  Future<PlayInfo> play(Song song) async {
    final json = await _request(
      'POST',
      '/api/v1/play',
      body: {'song': song.toJson()},
      timeout: const Duration(minutes: 4),
    ) as Map<String, dynamic>;
    final path = '${json['url'] ?? ''}';
    if (path.isEmpty) throw ApiException(0, '平台没有返回可播放地址');
    return PlayInfo(
      url: '$baseUrl$path',
      ext: '${json['ext'] ?? ''}',
      preview: json['preview'] == true,
      fallbackSource: '${json['resolvedSource'] ?? ''}',
      fallbackName: '${json['resolvedName'] ?? ''}',
      fallbackArtist: '${json['resolvedArtist'] ?? ''}',
      fallbackCover: '${json['resolvedCover'] ?? ''}',
      source: '${json['source'] ?? ''}',
      expiresIn: (json['expiresIn'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Future<List<Collection>> collections() async {
    final json =
        await _request('GET', '/api/v1/collections') as Map<String, dynamic>;
    return (json['collections'] as List? ?? const [])
        .map((e) => Collection.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<Collection> collection(String id) async {
    final json = await _request(
      'GET',
      '/api/v1/collections/$id',
    ) as Map<String, dynamic>;
    return Collection.fromJson(json);
  }

  Future<Collection> createCollection(String name) async {
    final json = await _request(
      'POST',
      '/api/v1/collections',
      body: {'name': name},
    ) as Map<String, dynamic>;
    return Collection.fromJson(json);
  }

  Future<Collection> renameCollection(String id, String name) async {
    final json = await _request(
      'PATCH',
      '/api/v1/collections/$id',
      body: {'name': name},
    ) as Map<String, dynamic>;
    return Collection.fromJson(json);
  }

  Future<void> deleteCollection(String id) =>
      _request('DELETE', '/api/v1/collections/$id');

  Future<Collection> addSongs(String id, List<Song> songs) async {
    final json = await _request(
      'POST',
      '/api/v1/collections/$id/songs',
      body: {'songs': songs.map((e) => e.toJson()).toList()},
    ) as Map<String, dynamic>;
    return Collection.fromJson(json);
  }

  Future<Collection> removeSong(String id, Song song) async {
    final json = await _request(
      'DELETE',
      '/api/v1/collections/$id/songs',
      query: {'source': song.source, 'id': song.id},
    ) as Map<String, dynamic>;
    return Collection.fromJson(json);
  }

  Future<List<Song>> library({String query = ''}) async {
    final json = await _request(
      'GET',
      '/api/v1/library',
      query: {'q': query, 'limit': 500},
    ) as Map<String, dynamic>;
    return (json['songs'] as List? ?? const [])
        .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<List<Song>> rescanLibrary() async {
    final json = await _request(
      'POST',
      '/api/v1/library/scan',
      timeout: const Duration(seconds: 90),
    ) as Map<String, dynamic>;
    return (json['songs'] as List? ?? const [])
        .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  /// Reads tags for one local file without adding it to the library. Returns
  /// null when the core cannot inspect it, so callers can fall back to the
  /// file name.
  Future<Song?> inspectLocalFile(String path) async {
    try {
      final json = await _request(
        'GET',
        '/api/v1/library/inspect',
        query: {'path': path},
      ) as Map<String, dynamic>;
      final raw = json['song'];
      if (raw is! Map) return null;
      return Song.fromJson(raw.cast<String, dynamic>());
    } on ApiException {
      return null;
    }
  }

  /// Recommended playback gain, in dB (always <= 0), for a local file. The core
  /// measures EBU R128 loudness once and caches it; streams throw, so callers
  /// fall back to an unmodified volume.
  Future<double> loudnessGain(String path, String mode) async {
    final json = await _request(
      'GET',
      '/api/v1/loudness',
      query: {'path': path, 'mode': mode},
      timeout: const Duration(seconds: 120),
    ) as Map<String, dynamic>;
    return (json['gainDb'] as num?)?.toDouble() ?? 0;
  }

  /// One loudness gain for the whole play queue, so relative dynamics inside
  /// a playlist survive. Returns 0 when nothing in the queue is measurable.
  Future<double> loudnessQueueGain(List<String> paths) async {
    if (paths.isEmpty) return 0;
    final json = await _request(
      'POST',
      '/api/v1/loudness/queue',
      body: {'paths': paths},
      timeout: const Duration(seconds: 180),
    ) as Map<String, dynamic>;
    return (json['gainDb'] as num?)?.toDouble() ?? 0;
  }

  Future<void> deleteLocalSong(Song song) async {
    final path = song.extra['path'] ?? '';
    if (path.isEmpty) return;
    await _request('DELETE', '/api/v1/library', query: {'path': path});
  }

  /// Deletes several local files at once and returns how many were removed.
  Future<int> deleteLocalSongs(List<Song> songs) async {
    final paths = [
      for (final song in songs)
        if ((song.extra['path'] ?? '').isNotEmpty) song.extra['path']!,
    ];
    if (paths.isEmpty) return 0;
    final json = await _request(
      'POST',
      '/api/v1/library/delete',
      body: {'paths': paths},
    ) as Map<String, dynamic>;
    return (json['deleted'] as num?)?.toInt() ?? 0;
  }

  /// Quarantines local files by renaming them to `*.trash`. The audio is never
  /// deleted and lyric/cover sidecars travel with it, so this is the safe way
  /// to clean up duplicates from the UI.
  Future<TrashOutcome> trashLocalSongs(
    List<String> paths, {
    bool apply = false,
  }) async {
    if (paths.isEmpty) {
      return const TrashOutcome(applied: false, moved: [], skipped: []);
    }
    final json = await _request(
      'POST',
      '/api/v1/library/trash',
      body: {'paths': paths, 'apply': apply},
      timeout: const Duration(seconds: 90),
    ) as Map<String, dynamic>;
    return TrashOutcome.fromJson(json);
  }

  /// ffmpeg capabilities for the toolbox. [refresh] bypasses the core's short
  /// probe cache, e.g. right after installing ffmpeg.
  Future<ToolCapabilities> toolCapabilities({bool refresh = false}) async {
    final json = await _request(
      'GET',
      '/api/v1/tools/capabilities',
      query: {if (refresh) 'refresh': '1'},
      timeout: const Duration(seconds: 15),
    ) as Map<String, dynamic>;
    return ToolCapabilities.fromJson(json);
  }

  Future<ToolMediaInfo> inspectToolMedia(String path) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/inspect',
      body: {'path': path},
      timeout: const Duration(seconds: 20),
    ) as Map<String, dynamic>;
    return ToolMediaInfo.fromJson(json);
  }

  /// Registers the in-app platform codec worker capabilities with the core.
  Future<ToolCapabilities> registerToolRuntime(
    Map<String, dynamic> body,
  ) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/runtime',
      body: body,
      timeout: const Duration(seconds: 20),
    ) as Map<String, dynamic>;
    return ToolCapabilities.fromJson(json);
  }

  /// Claims the next queued job for the platform worker, or null when idle.
  Future<Map<String, dynamic>?> claimNextToolJob() async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs/next',
      body: const <String, dynamic>{},
      timeout: const Duration(seconds: 20),
    );
    if (json is! Map || json['job'] == null) return null;
    return json.cast<String, dynamic>();
  }

  Future<ToolJob> fetchToolJob(String id) async {
    final json = await _request(
      'GET',
      '/api/v1/tools/jobs/$id',
      timeout: const Duration(seconds: 15),
    ) as Map<String, dynamic>;
    return ToolJob.fromJson(json);
  }

  Future<ToolJob> reportToolProgress(String id, double progress) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs/$id/progress',
      body: {'progress': progress},
      timeout: const Duration(seconds: 15),
    ) as Map<String, dynamic>;
    return ToolJob.fromJson(json);
  }

  Future<ToolJob> completeToolJob(
    String id, {
    required String output,
    List<String> notes = const [],
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs/$id/complete',
      body: {'output': output, 'notes': notes},
      timeout: const Duration(seconds: 20),
    ) as Map<String, dynamic>;
    return ToolJob.fromJson(json);
  }

  Future<ToolJob> failToolJob(
    String id, {
    required String errorKind,
    required String error,
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs/$id/fail',
      body: {'errorKind': errorKind, 'error': error},
      timeout: const Duration(seconds: 15),
    ) as Map<String, dynamic>;
    return ToolJob.fromJson(json);
  }

  Future<List<ToolJob>> toolJobs() async {
    final json =
        await _request('GET', '/api/v1/tools/jobs') as Map<String, dynamic>;
    return [
      for (final item in json['jobs'] as List? ?? const [])
        ToolJob.fromJson((item as Map).cast<String, dynamic>()),
    ];
  }

  /// [body] is the `POST /api/v1/tools/jobs` payload: kind, inputs, outputDir and
  /// an options map. Throws [ApiException] when every input was refused.
  Future<ToolEnqueueResult> enqueueToolJobs(Map<String, dynamic> body) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs',
      body: body,
      timeout: const Duration(seconds: 60),
    ) as Map<String, dynamic>;
    return ToolEnqueueResult.fromJson(json);
  }

  Future<void> cancelToolJob(String id) async {
    await _request('POST', '/api/v1/tools/jobs/$id/cancel');
  }

  Future<void> retryToolJob(String id) async {
    await _request('POST', '/api/v1/tools/jobs/$id/retry');
  }

  Future<void> removeToolJob(String id) async {
    await _request('DELETE', '/api/v1/tools/jobs/$id');
  }

  Future<int> clearFinishedToolJobs() async {
    final json = await _request(
      'POST',
      '/api/v1/tools/jobs/clear',
    ) as Map<String, dynamic>;
    return (json['removed'] as num?)?.toInt() ?? 0;
  }

  /// Dry run of an encoding repair. Nothing is written.
  Future<RepairPlan> repairPreview({
    required List<String> paths,
    List<String> ops = const [],
    String conflict = 'skip',
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/repair/preview',
      body: {'paths': paths, 'ops': ops, 'conflict': conflict},
      timeout: const Duration(seconds: 120),
    ) as Map<String, dynamic>;
    return RepairPlan.fromJson(json);
  }

  /// Applies the same request that was previewed and returns the record that
  /// can be rolled back later.
  Future<ToolRepairRecord> repairApply({
    required List<String> paths,
    List<String> ops = const [],
    String conflict = 'skip',
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/repair/apply',
      body: {'paths': paths, 'ops': ops, 'conflict': conflict},
      timeout: const Duration(seconds: 180),
    ) as Map<String, dynamic>;
    return ToolRepairRecord.fromJson(
      (json['record'] as Map).cast<String, dynamic>(),
    );
  }

  Future<List<ToolRepairRecord>> repairRecords() async {
    final json =
        await _request('GET', '/api/v1/tools/repairs') as Map<String, dynamic>;
    return [
      for (final item in json['records'] as List? ?? const [])
        ToolRepairRecord.fromJson((item as Map).cast<String, dynamic>()),
    ];
  }

  Future<ToolRepairRecord> rollbackRepair(String id) async {
    final json = await _request(
      'POST',
      '/api/v1/tools/repairs/$id/rollback',
      timeout: const Duration(seconds: 120),
    ) as Map<String, dynamic>;
    return ToolRepairRecord.fromJson(
      (json['record'] as Map).cast<String, dynamic>(),
    );
  }

  /// Groups local files that normalize to the same artist + title. The core
  /// re-scans first, so a track downloaded a minute ago is already counted.
  Future<List<DuplicateGroup>> libraryDuplicates() async {
    final json = await _request(
      'GET',
      '/api/v1/library/duplicates',
      timeout: const Duration(seconds: 120),
    ) as Map<String, dynamic>;
    return [
      for (final group in (json['groups'] as List? ?? const []))
        DuplicateGroup.fromJson((group as Map).cast<String, dynamic>()),
    ];
  }

  /// Stores user-edited title/artist/album for a local track. The audio file
  /// is not modified; the backend keeps the overrides in its SQLite database.
  Future<Song> updateLocalMeta(
    Song song, {
    required String name,
    required String artist,
    required String album,
  }) async {
    final path = song.extra['path'] ?? '';
    if (path.isEmpty) throw ApiException(0, '缺少本地文件路径');
    final json = await _request(
      'PATCH',
      '/api/v1/library/meta',
      body: {'path': path, 'name': name, 'artist': artist, 'album': album},
    ) as Map<String, dynamic>;
    return Song.fromJson((json['song'] as Map).cast<String, dynamic>());
  }

  /// Fetches cover art and lyrics for a local track from an online song and
  /// returns the refreshed local song.
  Future<Song> applyLocalAssets(Song local, Song source) async {
    final path = local.extra['path'] ?? '';
    if (path.isEmpty) throw ApiException(0, '缺少本地文件路径');
    final json = await _request(
      'POST',
      '/api/v1/library/assets',
      body: {'path': path, 'song': source.toJson()},
      timeout: const Duration(minutes: 3),
    ) as Map<String, dynamic>;
    return Song.fromJson((json['song'] as Map).cast<String, dynamic>());
  }

  /// Long-polls core for shared-state changes so edits made by the CLI/MCP (for
  /// example a new playlist or a changed download folder) show up in the app
  /// without a restart. Omitting [since] starts from the current cursor.
  Future<({List<CoreEvent> events, int cursor})> recentEvents({
    String types = '',
    int? since,
    int waitSeconds = 20,
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/events/recent',
      query: {
        if (types.isNotEmpty) 'type': types,
        if (since != null) 'since': '$since',
        'wait': '$waitSeconds',
      },
      timeout: Duration(seconds: waitSeconds + 15),
    ) as Map<String, dynamic>;
    final events = (json['events'] as List? ?? const []).map((raw) {
      final map = (raw as Map).cast<String, dynamic>();
      return CoreEvent(
        type: '${map['type'] ?? ''}',
        data: (map['data'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
    }).toList();
    final cursor = (json['cursor'] as num?)?.toInt() ?? since ?? 0;
    return (events: events, cursor: cursor);
  }

  Future<({List<DownloadTask> tasks, Set<String> downloaded})>
  downloads() async {
    final json =
        await _request('GET', '/api/v1/downloads') as Map<String, dynamic>;
    final tasks = (json['tasks'] as List? ?? const [])
        .map((e) => DownloadTask.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    final downloaded = <String>{
      for (final key in json['downloaded'] as List? ?? const []) '$key',
    };
    return (tasks: tasks, downloaded: downloaded);
  }

  /// [minBitrate] is a legacy hard floor in kbps (0 = no floor),
  /// [preferLossless] is the legacy lossless preference. [profile] is the
  /// product quality profile (compact/standard/high/lossless/best); [format]
  /// optionally requires a compatible container such as mp3; [tier] pins an
  /// explicit source tier and [bitrate] caps lossy output target bitrate.
  Future<DownloadEnqueueResult> download(
    List<Song> songs, {
    int minBitrate = 0,
    bool preferLossless = false,
    String profile = '',
    String format = '',
    String tier = '',
    int bitrate = 0,
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/download',
      body: {
        'songs': songs.map((e) => e.toJson()).toList(),
        if (minBitrate > 0) 'minBitrate': minBitrate,
        if (preferLossless) 'preferLossless': true,
        if (profile.isNotEmpty) 'profile': profile,
        if (format.isNotEmpty) 'format': format,
        if (tier.isNotEmpty) 'tier': tier,
        if (bitrate > 0) 'bitrate': bitrate,
      },
    ) as Map<String, dynamic>;
    return DownloadEnqueueResult(
      queued: (json['total'] as num?)?.toInt() ?? 0,
      skipped: (json['skipped'] as num?)?.toInt() ?? 0,
      needsMetadata: (json['needsMetadata'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
      minBitrate: (json['minBitrate'] as num?)?.toInt() ?? 0,
      preferLossless: json['preferLossless'] == true,
      tasks: (json['tasks'] as List? ?? const [])
          .map((e) => DownloadTask.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Fetches runtime quality capability/entitlement reports per source.
  /// Results are cached by the core; pass [refresh] to bypass the cache.
  Future<List<SourceQualityReport>> fetchQualities({
    List<String> sources = const [],
    bool refresh = false,
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/qualities',
      query: {
        if (sources.isNotEmpty) 'sources': sources.join(','),
        if (refresh) 'refresh': 'true',
      },
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return (json['sources'] as List? ?? const [])
        .map(
          (e) =>
              SourceQualityReport.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  Future<void> removeDownload(String id) =>
      _request('DELETE', '/api/v1/downloads/$id');

  Future<void> retryDownload(String id) =>
      _request('POST', '/api/v1/downloads/$id/retry');

  Future<void> repairDownload(String id) =>
      _request('POST', '/api/v1/downloads/$id/repair');

  /// Queues asset repair for every finished download missing lyrics/cover.
  Future<int> repairMissingDownloads() async {
    final json = await _request(
      'POST',
      '/api/v1/downloads/repair',
    ) as Map<String, dynamic>;
    return (json['queued'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, String>> cookies() async {
    final json =
        await _request('GET', '/api/v1/cookies') as Map<String, dynamic>;
    final raw = json['cookies'];
    if (raw is! Map) return {};
    return raw.map((key, value) => MapEntry('$key', '$value'));
  }

  Future<void> setCookie(String source, String value) async {
    await _request(
      'PUT',
      '/api/v1/cookies',
      body: {'source': source, 'value': value},
    );
  }

  Future<QrSession> loginCreate(String source, {String type = ''}) async {
    final json = await _request(
      'POST',
      '/api/v1/login/$source/create',
      query: {if (type.isNotEmpty) 'type': type},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    final expires = json['expiresAt'];
    final rawExtra = json['extra'];
    final extra = <String, String>{};
    if (rawExtra is Map) {
      rawExtra.forEach((key, value) {
        if (value != null) extra['$key'] = '$value';
      });
    }
    return QrSession(
      key: '${json['key'] ?? ''}',
      source: '${json['source'] ?? ''}',
      imageUrl: '${json['imageUrl'] ?? ''}',
      url: '${json['url'] ?? ''}',
      state: '${json['state'] ?? ''}',
      // The core forwards the platform's Unix seconds.
      expiresAt: expires is num && expires > 0
          ? DateTime.fromMillisecondsSinceEpoch(expires.toInt() * 1000)
          : null,
      extra: extra,
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Polls a pending QR login. The backend registers this route as POST, so a
  /// GET is answered with 405 and scanning would never complete.
  Future<QrStatus> loginCheck(
    String source,
    String key, {
    String type = '',
  }) async {
    final json = await _request(
      'POST',
      '/api/v1/login/$source/check',
      query: {'key': key, if (type.isNotEmpty) 'type': type},
    ) as Map<String, dynamic>;
    Map<String, String> stringMap(Object? raw) {
      final map = <String, String>{};
      if (raw is Map) {
        raw.forEach((key, value) {
          if (value != null) map['$key'] = '$value';
        });
      }
      return map;
    }

    return QrStatus(
      status: '${json['status'] ?? ''}',
      source: '${json['source'] ?? ''}',
      key: '${json['key'] ?? ''}',
      message: '${json['message'] ?? ''}',
      cookie: '${json['cookie'] ?? ''}',
      cookies: stringMap(json['cookies']),
      extra: stringMap(json['extra']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Reports playback state so the core, CLI and MCP tools can inspect it.
  Future<void> reportPlayerState(Map<String, dynamic> state) async {
    await _request('PUT', '/api/v1/player', body: state);
  }

  /// Long-polls for transport commands queued by the core. The returned cursor
  /// must be passed back on the next call so no command is applied twice.
  Future<({int cursor, List<Map<String, dynamic>> commands})>
  pollPlayerCommands({
    required int since,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final json = await _request(
      'GET',
      '/api/v1/player/commands',
      query: {'since': since, 'timeout': timeout.inSeconds},
      timeout: timeout + const Duration(seconds: 10),
    ) as Map<String, dynamic>;
    final raw = json['commands'];
    final commands = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) commands.add(item.cast<String, dynamic>());
      }
    }
    return (
      cursor: (json['cursor'] as num?)?.toInt() ?? since,
      commands: commands,
    );
  }

  /// Tells the core this player window is gone so commands stop being queued.
  Future<void> disconnectPlayer(String clientId) async {
    await _request('DELETE', '/api/v1/player', query: {'clientId': clientId});
  }

  Future<List<ExportPreset>> fetchExportPresets({bool refresh = false}) async {
    final json = await _request(
      'GET',
      '/api/v1/exports/presets',
      query: {if (refresh) 'refresh': '1'},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return (json['presets'] as List? ?? const [])
        .map((e) => ExportPreset.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<ExportPreset> saveExportPreset(ExportPreset preset) async {
    final json = await _request(
      'POST',
      '/api/v1/exports/presets',
      body: preset.toJson(),
    ) as Map<String, dynamic>;
    return ExportPreset.fromJson(json);
  }

  Future<void> deleteExportPreset(String id) async {
    await _request('DELETE', '/api/v1/exports/presets/$id');
  }

  Future<List<ExportJob>> exportJobs() async {
    final json =
        await _request('GET', '/api/v1/exports') as Map<String, dynamic>;
    return (json['jobs'] as List? ?? const [])
        .map((e) => ExportJob.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<ExportJob> exportJob(String id) async {
    final json =
        await _request('GET', '/api/v1/exports/$id') as Map<String, dynamic>;
    return ExportJob.fromJson(json);
  }

  /// Resolves selectors and returns the plan (count, estimate, free space,
  /// warnings) without writing files or creating a persistent job.
  Future<ExportJob> previewExport(Map<String, dynamic> body) async {
    final json = await _request(
      'POST',
      '/api/v1/exports/preview',
      body: body,
      timeout: const Duration(seconds: 180),
    ) as Map<String, dynamic>;
    return ExportJob.fromJson(json);
  }

  Future<ExportJob> createExport(Map<String, dynamic> body) async {
    final json = await _request(
      'POST',
      '/api/v1/exports',
      body: body,
      timeout: const Duration(seconds: 180),
    ) as Map<String, dynamic>;
    return ExportJob.fromJson(json);
  }

  Future<ExportJob> cancelExport(String id) async {
    final json = await _request(
      'POST',
      '/api/v1/exports/$id/cancel',
      body: const {},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return ExportJob.fromJson(json);
  }

  Future<ExportJob> retryExport(String id) async {
    final json = await _request(
      'POST',
      '/api/v1/exports/$id/retry',
      body: const {},
      timeout: const Duration(seconds: 30),
    ) as Map<String, dynamic>;
    return ExportJob.fromJson(json);
  }

  /// URL for a cover image stored next to a local download.
  String localCoverUrl(String path) =>
      '$baseUrl/api/v1/library/cover?path=${Uri.encodeQueryComponent(path)}&token=$_coverCredential';

  String coverUrl(String? raw, {String source = ''}) {
    if (raw == null || raw.trim().isEmpty) return '';
    if (raw.startsWith('/api/v1/library/cover')) {
      final separator = raw.contains('?') ? '&' : '?';
      return '$baseUrl$raw${separator}token=$_coverCredential';
    }
    if (raw.startsWith('/api/v1/')) {
      final separator = raw.contains('?') ? '&' : '?';
      return '$baseUrl$raw${separator}token=$_coverCredential';
    }
    return '$baseUrl/api/v1/cover?url=${Uri.encodeQueryComponent(raw)}&source=$source&token=$_coverCredential';
  }

  void close() => _client.close();
}
