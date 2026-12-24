import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'background_work.dart';
import 'local_import.dart';
import 'models.dart';
import 'storage_bridge.dart';

class AppState extends ChangeNotifier {
  AppState(this.api);

  final ApiClient api;

  /// Minimum gap between automatic desktop rescans when the window regains
  /// focus. Kept here so both the shell and tests use the same rule.
  static const Duration autoRescanInterval = Duration(seconds: 30);

  /// Pure helper for the focus-triggered rescan throttle.
  static bool scanDue(DateTime? lastScan, DateTime now) {
    if (lastScan == null) return true;
    return now.difference(lastScan) >= autoRescanInterval;
  }

  List<SourceInfo> sources = const [];
  List<String> defaultSources = const [];
  Map<String, SourceStatus> sourceStatuses = const {};
  bool sourceStatusLoading = false;
  String sourceStatusError = '';
  AppSettings settings = const AppSettings();
  List<Collection> collections = const [];
  List<Song> localSongs = const [];
  List<DownloadTask> downloads = const [];

  /// Called after [localSongs] is refreshed so the player can rewrite stale
  /// metadata in the persisted queue. Wired up by `main.dart`; tests and
  /// headless callers can leave it null.
  void Function()? onLocalSongsChanged;

  /// Set by `main.dart` once the player exists. Loudness settings live in the
  /// backend (shared with the CLI), so AppState forwards changes to the player.
  void Function(String mode, double targetLufs)? onLoudnessChanged;

  /// `source\0id` for every finished download whose file is still on disk.
  /// Maintained by the backend so clearing the task list does not forget it.
  Set<String> downloadedKeys = const {};
  bool ready = false;
  bool scanning = false;
  String? lastError;
  Timer? _downloadTimer;
  bool _pollingDownloads = false;

  /// Cursor of the core event stream used by [_eventSyncLoop].
  int _eventCursor = 0;
  bool _eventSyncStarted = false;
  bool _disposed = false;

  /// Whether tapping a song opens the full now-playing page right away.
  /// Purely a UI preference, so it lives in shared_preferences instead of the
  /// backend settings file.
  bool tapSongOpensPlayer = true;
  static const _prefTapSongOpensPlayer = 'ui.tap_song_opens_player';

  /// Whether the accent colour follows the playing artwork. Off by default:
  /// a fixed accent is part of the product's identity, so the derived one is an
  /// opt-in rather than the first thing a new user sees.
  bool accentFromCover = false;
  static const _prefAccentFromCover = 'ui.accent_from_cover';

  /// Whether the wide desktop shell docks the play queue panel on the right.
  /// Kept as a UI preference so the layout opens the same way next launch.
  bool playQueueOpen = true;
  static const _prefPlayQueueOpen = 'ui.play_queue_open';

  /// Whether the wide desktop shell shows the labelled 236px sidebar or the
  /// 78px icon rail. Null means "auto": follow the window width. An explicit
  /// choice (the user pressed the toggle) wins over the width rule, otherwise a
  /// collapsed sidebar on a narrow window would have no way back.
  bool? sidebarCollapsed;
  static const _prefSidebarCollapsed = 'ui.sidebar_collapsed';

  /// Whether the app checks for a new release once at startup. On by default:
  /// an update nobody is told about is an update nobody installs. The check is
  /// silent — a failure never surfaces, and a hit only raises the update pill.
  bool autoCheckUpdates = true;
  static const _prefAutoCheckUpdates = 'ui.auto_check_updates';

  /// Recently played songs, newest first. Persisted locally so the home page
  /// can offer "继续听" without an account.
  List<Song> recentSongs = const [];
  static const _prefRecentSongs = 'library.recent_songs';
  static const _recentLimit = 50;

  Future<void> _loadUiPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      tapSongOpensPlayer = prefs.getBool(_prefTapSongOpensPlayer) ?? true;
      playQueueOpen = prefs.getBool(_prefPlayQueueOpen) ?? true;
      sidebarCollapsed = prefs.getBool(_prefSidebarCollapsed);
      accentFromCover = prefs.getBool(_prefAccentFromCover) ?? false;
      autoCheckUpdates = prefs.getBool(_prefAutoCheckUpdates) ?? true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _loadRecentSongs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_prefRecentSongs) ?? const [];
      final songs = <Song>[];
      for (final item in stored) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is Map) {
            songs.add(Song.fromJson(decoded.cast<String, dynamic>()));
          }
        } catch (_) {}
      }
      recentSongs = songs;
      notifyListeners();
    } catch (_) {}
  }

  /// Called whenever a track starts, including auto-advance.
  Future<void> recordPlayed(Song song) async {
    final next = <Song>[
      song,
      ...recentSongs.where((e) => e.key != song.key),
    ].take(_recentLimit).toList();
    recentSongs = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefRecentSongs, [
        for (final item in next) jsonEncode(item.toJson()),
      ]);
    } catch (_) {}
  }

  Future<void> setTapSongOpensPlayer(bool value) async {
    tapSongOpensPlayer = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefTapSongOpensPlayer, value);
    } catch (_) {}
  }

  Future<void> setAccentFromCover(bool value) async {
    accentFromCover = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefAccentFromCover, value);
    } catch (_) {}
  }

  Future<void> setPlayQueueOpen(bool value) async {
    playQueueOpen = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPlayQueueOpen, value);
    } catch (_) {}
  }

  Future<void> setSidebarCollapsed(bool value) async {
    sidebarCollapsed = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefSidebarCollapsed, value);
    } catch (_) {}
  }

  Future<void> setAutoCheckUpdates(bool value) async {
    autoCheckUpdates = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefAutoCheckUpdates, value);
    } catch (_) {}
  }

  /// Whether the wide desktop shell shows the now-playing view inside its
  /// content area instead of pushing a full-screen route. Transient: the
  /// detail page is not restored after a restart.
  bool nowPlayingOpen = false;

  void setNowPlayingOpen(bool value) {
    if (nowPlayingOpen == value) return;
    nowPlayingOpen = value;
    notifyListeners();
  }

  /// Refreshes the recently played entry after a local song's metadata or
  /// artwork changed, so the home page does not keep showing the old title.
  Future<void> replaceRecentSong(Song song) async {
    final index = recentSongs.indexWhere((e) => e.key == song.key);
    if (index < 0) return;
    final next = List<Song>.of(recentSongs);
    next[index] = song;
    recentSongs = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefRecentSongs, [
        for (final item in next) jsonEncode(item.toJson()),
      ]);
    } catch (_) {}
  }

  /// Task id -> where the exported copy lives (Android only).
  final Map<String, String> exportedLocations = {};
  final Map<String, String> exportErrors = {};
  final Set<String> _exportedTasks = {};

  Collection? get favorites {
    for (final collection in collections) {
      if (collection.isFavorites) return collection;
    }
    return null;
  }

  Set<String> get favoriteKeys =>
      favorites?.songs.map((e) => e.key).toSet() ?? <String>{};

  SourceInfo? sourceInfo(String id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// The sources the user kept switched on, in the order the core lists them.
  ///
  /// Every chip row, picker and source-aware list reads this instead of
  /// [sources] so platforms that do not work from the user's network (Spotify,
  /// JOOX, …) stay out of the way until they are turned on in 设置 › 音源.
  /// Enabled sources in the user's configured order. Empty means all.
  List<SourceInfo> get enabledSources {
    final enabled = settings.enabledSources;
    if (enabled.isEmpty) return List<SourceInfo>.of(sources);
    final byId = {for (final s in sources) s.id: s};
    final ordered = <SourceInfo>[];
    for (final id in enabled) {
      final s = byId[id];
      if (s != null) ordered.add(s);
    }
    return ordered;
  }

  List<SourceInfo> get orderedSources => enabledSources;
  List<SourceInfo> get orderedEnabledSources => enabledSources;

  String sourceName(String id) => sourceInfo(id)?.name ?? id;

  SourceStatus? sourceStatus(String id) => sourceStatuses[id];

  /// Enabled sources supporting a capability feature (`search_song`,
  /// `search_playlist`, `search_album`, `toplists`, `hot_songs`, `categories`,
  /// `category_playlists`, `recommend`, `user_playlists`, `qr_login`, ...).
  List<SourceInfo> enabledSourcesSupporting(String feature) => [
    for (final source in enabledSources)
      if (source.supports(feature)) source,
  ];

  /// Fetches runtime source status/probes from the core. Failures stay
  /// non-fatal: pages keep using the static capability registry and show a
  /// retry/status hint instead of breaking.
  Future<void> refreshSourceStatuses({
    List<String> sources = const [],
    bool probe = false,
    bool refresh = false,
  }) async {
    if (sourceStatusLoading) return;
    sourceStatusLoading = true;
    sourceStatusError = '';
    notifyListeners();
    try {
      final rows = await api.fetchSourceStatuses(
        sources: sources.isEmpty
            ? enabledSources.map((e) => e.id).toList(growable: false)
            : sources,
        probe: probe,
        refresh: refresh,
      );
      if (_disposed) return;
      sourceStatuses = {for (final row in rows) row.source: row};
    } catch (error) {
      if (_disposed) return;
      sourceStatusError = error is ApiException ? error.message : '$error';
    } finally {
      if (!_disposed) {
        sourceStatusLoading = false;
        notifyListeners();
      }
    }
  }

  /// Two-phase boot so the first screen is not blocked by heavy payloads:
  /// settings and sources resolve first (the shell needs both), playlists and
  /// the local library fill in afterwards while pages show their skeletons.
  /// [ready] still means "everything loaded" and flips when phase 2 finishes.
  Future<void> initialize() async {
    unawaited(_loadUiPrefs());
    unawaited(_loadRecentSongs());
    final results = await Future.wait([
      // Cover URLs appear in MPRIS/media metadata, so fetch the read-only cover
      // credential before any player state can be published.
      api.ensureCoverToken(),
      api.fetchSources(),
      api.fetchSettings(),
    ]);
    final sourceResult =
        results[1] as ({List<SourceInfo> sources, List<String> defaults});
    sources = sourceResult.sources;
    defaultSources = sourceResult.defaults;
    settings = results[2] as AppSettings;
    if (settings.defaultSearch.isNotEmpty)
      defaultSources = settings.defaultSearch;
    syncDefaultSources();
    unawaited(_loadLibraryData());
    unawaited(refreshDownloads());
    _startEventSync();
  }

  /// Phase 2 of [initialize]: the two heaviest payloads (playlists, local
  /// library) load on their own; [ready] flips once they land, whatever the
  /// outcome, so pages never wait on a skeleton forever.
  Future<void> _loadLibraryData() async {
    try {
      final results = await Future.wait([api.collections(), api.library()]);
      if (_disposed) return;
      collections = results[0] as List<Collection>;
      localSongs = results[1] as List<Song>;
      onLocalSongsChanged?.call();
    } catch (_) {
      // The pages keep their own error/empty handling; a failed payload must
      // not leave the app stuck on skeletons.
    } finally {
      if (!_disposed) {
        ready = true;
        notifyListeners();
      }
    }
  }

  /// Keeps app-side state in step with changes made outside the app (CLI, MCP,
  /// another HTTP client). Playlists and settings used to be loaded once at
  /// startup, so an agent-created playlist stayed invisible until a restart.
  void _startEventSync() {
    if (_eventSyncStarted) return;
    _eventSyncStarted = true;
    unawaited(_eventSyncLoop());
  }

  Future<void> _eventSyncLoop() async {
    while (!_disposed) {
      try {
        final result = await api.recentEvents(
          types: 'collection,settings',
          since: _eventCursor == 0 ? null : _eventCursor,
          waitSeconds: 20,
        );
        if (_disposed) return;
        _eventCursor = result.cursor;
        final changed = result.events.map((event) => event.type).toSet();
        if (changed.any((type) => type.startsWith('collection.'))) {
          await refreshCollections();
        }
        if (changed.contains('settings.changed')) {
          await _reloadSettings();
        }
      } catch (_) {
        // A dropped long poll (core restarting, network hiccup) must not kill
        // the sync loop; retry quietly after a short pause.
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
  }

  Future<void> _reloadSettings() async {
    try {
      final next = await api.fetchSettings();
      if (_disposed) return;
      settings = next;
      if (next.defaultSearch.isNotEmpty) defaultSources = next.defaultSearch;
      syncDefaultSources();
      onLoudnessChanged?.call(next.loudnessMode, next.loudnessTarget);
      notifyListeners();
    } catch (_) {
      // Keep the previous settings when the refresh fails.
    }
  }

  Future<void> refreshCollections() async {
    collections = await api.collections();
    notifyListeners();
  }

  /// Re-reads settings and playlists after a backup restore so the current
  /// page reflects merged data immediately.
  Future<void> refreshAfterRestore() async {
    await Future.wait([_reloadSettings(), refreshCollections()]);
  }

  Future<void> refreshLibrary() async {
    localSongs = await api.library();
    onLocalSongsChanged?.call();
    notifyListeners();
  }

  Future<void> rescanLibrary() async {
    if (scanning) return;
    scanning = true;
    _lastLibraryScan = DateTime.now();
    notifyListeners();
    try {
      localSongs = await api.rescanLibrary();
      onLocalSongsChanged?.call();
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  DateTime? _lastLibraryScan;

  /// Refreshes the local library when the desktop window regains focus, unless
  /// a scan is already running or the last one was recent.
  Future<void> rescanLibraryIfStale() async {
    if (!ready || scanning) return;
    if (!scanDue(_lastLibraryScan, DateTime.now())) return;
    await rescanLibrary();
  }

  /// Removes several downloaded files and refreshes the local list.
  Future<int> deleteLocalSongs(List<Song> songs) async {
    if (songs.isEmpty) return 0;
    final deleted = await api.deleteLocalSongs(songs);
    await refreshLibrary();
    // The backend download index checks the file, so refresh it as well and
    // the songs become downloadable again right away.
    await refreshDownloads();
    return deleted;
  }

  /// True while `Music/Soundisle` is being copied back into the private library.
  bool importingExported = false;

  /// Restores local music from the shared `Music/Soundisle` folder, e.g. after a
  /// reinstall wiped the app-private download directory.
  Future<ImportSummary?> importExportedMusic() async {
    if (!StorageBridge.supported) return null;
    final dir = settings.downloadDir;
    if (dir.isEmpty) return null;
    importingExported = true;
    notifyListeners();
    try {
      final summary = await StorageBridge.importExported(dir: dir);
      if (summary != null && summary.imported > 0) {
        await rescanLibrary();
      }
      return summary;
    } finally {
      importingExported = false;
      notifyListeners();
    }
  }

  /// True while the device file picker is copying audio into the library.
  bool importingLocalAudio = false;

  /// Lets a phone or tablet copy audio files from the system picker into the
  /// local library, then rescans so they appear immediately.
  Future<LocalImportSummary?> importLocalAudioFiles() async {
    if (!LocalAudioImport.supported) return null;
    final dir = settings.downloadDir;
    if (dir.isEmpty) return null;
    importingLocalAudio = true;
    notifyListeners();
    try {
      final summary = await LocalAudioImport.pick(destinationDir: dir);
      if (summary != null && summary.imported > 0) {
        await rescanLibrary();
      }
      return summary;
    } finally {
      importingLocalAudio = false;
      notifyListeners();
    }
  }

  Future<void> refreshDownloads() async {
    final result = await api.downloads();
    downloads = result.tasks;
    downloadedKeys = result.downloaded;
    _syncDownloadPolling();
    notifyListeners();
    unawaited(_exportFinishedDownloads());
    unawaited(syncBackgroundWork());
  }

  /// True when a finished copy of [song] still exists on disk.
  bool isDownloaded(Song song) => downloadedKeys.contains(song.downloadKey);

  /// True while [song] is waiting in the queue or being fetched.
  bool isDownloading(Song song) => downloads.any(
    (task) =>
        task.songKey == song.downloadKey &&
        (task.status == 'waiting' || task.status == 'downloading'),
  );

  /// True while a download or asset repair is still running.
  bool get hasActiveDownloads => downloads.any(
    (task) =>
        task.status == 'waiting' ||
        task.status == 'downloading' ||
        task.repairing,
  );

  /// Polls only while something is running. A permanent 2s timer kept waking
  /// the CPU and hitting the local API even when the download list was idle.
  void _syncDownloadPolling() {
    if (hasActiveDownloads) {
      _downloadTimer ??= Timer.periodic(
        const Duration(seconds: 2),
        (_) => _pollDownloads(),
      );
    } else {
      _downloadTimer?.cancel();
      _downloadTimer = null;
    }
  }

  /// Copies finished downloads out of the app-private directory so the files
  /// are visible in the system file manager / other music apps.
  Future<void> _exportFinishedDownloads() async {
    if (!StorageBridge.supported) return;
    var changed = false;
    for (final task in downloads) {
      if (task.status != 'done' || task.path.isEmpty) continue;
      if (_exportedTasks.contains(task.id)) continue;
      _exportedTasks.add(task.id);
      try {
        final location = await StorageBridge.exportAudio(
          path: task.path,
          fileName: p.basename(task.path),
        );
        if (location != null) {
          exportedLocations[task.id] = location;
          changed = true;
        }
      } on StorageException catch (error) {
        exportErrors[task.id] = error.message;
        changed = true;
      } catch (error) {
        exportErrors[task.id] = '$error';
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> _pollDownloads() async {
    if (_pollingDownloads) return;
    _pollingDownloads = true;
    try {
      final before = {for (final task in downloads) task.id: task.status};
      await refreshDownloads();
      final finished = downloads.any(
        (task) => task.status == 'done' && before[task.id] != 'done',
      );
      if (finished) await refreshLibrary();
    } catch (_) {
      // A transient local API error must not kill the polling loop.
    } finally {
      _pollingDownloads = false;
    }
  }

  /// Re-syncs download state after the app returns to foreground. Android may
  /// pause timers while backgrounded; this makes progress/export catch up.
  Future<void> resumeBackgroundTasks() async {
    if (!ready) return;
    try {
      await refreshDownloads();
    } catch (_) {}
    unawaited(syncBackgroundWork());
  }

  Future<void> syncBackgroundWork({bool? exportActive}) async {
    if (exportActive != null) {
      await BackgroundWorkService.setExportsActive(exportActive ? 1 : 0);
    }
    final activeDownloads = downloads
        .where(
          (task) =>
              task.status == 'waiting' ||
              task.status == 'downloading' ||
              task.repairing,
        )
        .length;
    await BackgroundWorkService.setDownloadsActive(
      activeDownloads,
      detail: activeDownloads > 0 ? '$activeDownloads 首歌曲下载中，可返回应用查看进度' : null,
    );
  }

  bool isFavorite(Song song) => favoriteKeys.contains(song.key);

  Future<bool> toggleFavorite(Song song) async {
    if (isFavorite(song)) {
      await api.removeSong('favorites', song);
    } else {
      await api.addSongs('favorites', [song]);
    }
    await refreshCollections();
    return isFavorite(song);
  }

  Future<Collection> createCollection(String name) async {
    final collection = await api.createCollection(name);
    await refreshCollections();
    return collection;
  }

  Future<void> deleteCollection(String id) async {
    await api.deleteCollection(id);
    await refreshCollections();
  }

  Future<void> addToCollection(String id, List<Song> songs) async {
    await api.addSongs(id, songs);
    await refreshCollections();
  }

  Future<void> removeFromCollection(String id, Song song) async {
    await api.removeSong(id, song);
    await refreshCollections();
  }

  Future<void> renameCollection(String id, String name) async {
    await api.renameCollection(id, name);
    await refreshCollections();
  }

  /// Intersects the saved search order with the enabled switches, so a source
  /// that was turned off silently drops out of search too.
  void syncDefaultSources() {
    final enabled = settings.enabledSources;
    final wanted = settings.defaultSearch;
    if (enabled.isEmpty) {
      if (wanted.isNotEmpty) defaultSources = wanted;
      return;
    }
    final keep = <String>[];
    for (final id in wanted) {
      if (enabled.contains(id) && !keep.contains(id)) keep.add(id);
    }
    defaultSources = keep.isEmpty ? enabled : keep;
  }

  Future<void> setDefaultSources(List<String> ids) async {
    final patch = _settingsPatch();
    patch['defaultSearchSources'] = ids;
    settings = await api.updateSettings(patch);
    syncDefaultSources();
    notifyListeners();
  }

  /// Switches platforms on or off. The list is also the chip order, so the
  /// first entry becomes the default source on every page.
  Future<void> setEnabledSources(List<String> ids) async {
    if (ids.isEmpty) return;
    final patch = _settingsPatch();
    patch['enabledSources'] = ids;
    settings = await api.updateSettings(patch);
    syncDefaultSources();
    notifyListeners();
  }

  Future<void> setThemeMode(String mode) async {
    final patch = _settingsPatch();
    patch['themeMode'] = mode;
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  Future<void> setFilenameTemplate(String template) async {
    final patch = _settingsPatch();
    patch['filenameTemplate'] = template;
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// Legacy alias kept for older call sites; maps to downloadProfile.
  Future<void> setPreferredQuality(String quality) async {
    final profile = parseQualityProfile(quality);
    await setDownloadProfile(profile);
  }

  /// Download quality profile: compact, standard, high, lossless or best.
  Future<void> setDownloadProfile(String profile) async {
    final patch = _settingsPatch();
    patch['downloadProfile'] = parseQualityProfile(profile);
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// Remembered exact download tier; empty falls back to the profile above.
  Future<void> setDownloadTier(String tier) async {
    final patch = _settingsPatch();
    patch['downloadTier'] = parseDownloadTier(tier);
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// Optional target format preference (empty means any format).
  Future<void> setPreferredFormat(String format) async {
    final patch = _settingsPatch();
    patch['preferredFormat'] = parseAudioFormat(format);
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// Independent playback quality profile.
  Future<void> setPlaybackQuality(String profile) async {
    final patch = _settingsPatch();
    patch['playbackQuality'] = parseQualityProfile(profile);
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// Bitrate floor and lossless preference implied by legacy preferredQuality.
  (int, bool) get downloadQualityOptions {
    switch (settings.preferredQuality) {
      case 'high':
        return (320, false);
      case 'lossless':
        return (0, true);
      default:
        return (0, false);
    }
  }

  Future<void> setSaveLyrics(bool enabled) async {
    final patch = _settingsPatch();
    patch['embedLyrics'] = enabled;
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  Future<void> setExportAssetsToSongFolder(bool enabled) async {
    final patch = _settingsPatch();
    patch['exportAssetsToSongFolder'] = enabled;
    settings = await api.updateSettings(patch);
    notifyListeners();
  }

  /// `off`, `track`, `queue` or `album`. Applied live by the player, no
  /// restart needed.
  Future<void> setLoudnessMode(String mode) async {
    final patch = _settingsPatch();
    patch['loudnessMode'] = mode;
    settings = await api.updateSettings(patch);
    onLoudnessChanged?.call(settings.loudnessMode, settings.loudnessTarget);
    notifyListeners();
  }

  Future<void> setLoudnessTarget(double targetLufs) async {
    final patch = _settingsPatch();
    patch['loudnessTargetLufs'] = targetLufs;
    settings = await api.updateSettings(patch);
    onLoudnessChanged?.call(settings.loudnessMode, settings.loudnessTarget);
    notifyListeners();
  }

  Map<String, dynamic> _settingsPatch() => {
    'downloadDir': settings.downloadDir,
    'filenameTemplate': settings.filenameTemplate,
    'embedLyrics': settings.embedLyrics,
    'exportAssetsToSongFolder': settings.exportAssetsToSongFolder,
    'assetCacheDir': settings.assetCacheDir,
    'loudnessMode': settings.loudnessMode,
    'loudnessTargetLufs': settings.loudnessTarget,
    'defaultSearchSources': settings.defaultSearch,
    'enabledSources': settings.enabledSources,
    'preferredQuality': settings.preferredQuality,
    'downloadProfile': settings.downloadProfile,
    'downloadTier': settings.downloadTier,
    'preferredFormat': settings.preferredFormat,
    'playbackQuality': settings.playbackQuality,
    'themeMode': settings.themeMode,
  };

  /// Downloads one or a batch of songs.
  ///
  /// With no overrides the core applies the saved download policy, including
  /// a remembered exact [AppSettings.downloadTier]. [profile]/[format]/[tier]
  /// override it for this request only; a non-empty [tier] pins that source
  /// version and ignores the generic format so no false transcode is reported.
  Future<DownloadEnqueueResult> downloadSongs(
    List<Song> songs, {
    String? profile,
    String? format,
    String? tier,
  }) async {
    late DownloadEnqueueResult result;
    if (profile == null && format == null && tier == null) {
      result = await api.download(songs);
    } else {
      final chosenTier = parseDownloadTier(tier ?? '');
      result = await api.download(
        songs,
        profile: chosenTier.isNotEmpty
            ? ''
            : parseQualityProfile(profile ?? settings.downloadProfile),
        format: chosenTier.isNotEmpty
            ? ''
            : parseAudioFormat(format ?? settings.preferredFormat),
        tier: chosenTier,
      );
    }
    await refreshDownloads();
    return result;
  }

  /// Snackbar text for a download request. Mentions skipped songs so a second
  /// tap on an already downloaded track does not look like a silent failure.
  String describeDownloadEnqueue(DownloadEnqueueResult result) {
    final suffix = StorageBridge.supported ? '，完成后会自动保存到系统音乐' : '';
    if (result.needsMetadata > 0) {
      final base = result.queued > 0
          ? '已加入下载队列 ${result.queued} 首'
          : '没有可下载的歌曲';
      return '$base，${result.needsMetadata} 首 B站视频需先填写歌曲信息$suffix';
    }
    if (result.queued == 0) {
      return result.skipped > 0 ? '这些歌曲已经在本地或下载队列中' : '没有可下载的歌曲';
    }
    if (result.skipped > 0) {
      return '已加入下载队列 ${result.queued} 首，${result.skipped} 首已存在$suffix';
    }
    return '已加入下载队列$suffix';
  }

  Future<void> removeDownload(String id) async {
    await api.removeDownload(id);
    await refreshDownloads();
  }

  /// Removes every finished/canceled/failed task with a single refresh instead
  /// of issuing one list request per row.
  Future<int> clearFinishedDownloads() async {
    final ids = downloads
        .where(
          (task) =>
              task.status == 'done' ||
              task.status == 'failed' ||
              task.status == 'canceled',
        )
        .map((task) => task.id)
        .toList();
    if (ids.isEmpty) return 0;
    for (final id in ids) {
      await api.removeDownload(id);
    }
    await refreshDownloads();
    return ids.length;
  }

  Future<void> retryDownload(String id) async {
    await api.retryDownload(id);
    await refreshDownloads();
  }

  Future<void> repairDownloadAssets(String id) async {
    await api.repairDownload(id);
    await refreshDownloads();
  }

  /// Repairs every finished download that still lacks lyrics or cover art.
  /// Returns how many tasks were queued.
  Future<int> repairMissingDownloadAssets() async {
    final queued = await api.repairMissingDownloads();
    await refreshDownloads();
    return queued;
  }

  @override
  void dispose() {
    _disposed = true;
    _downloadTimer?.cancel();
    unawaited(BackgroundWorkService.setDownloadsActive(0));
    super.dispose();
  }
}
