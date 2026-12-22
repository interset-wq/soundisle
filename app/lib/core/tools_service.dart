import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'platform_tool_worker.dart';
import 'platform_tools.dart';
import 'tool_models.dart';
import 'tool_presets.dart';

/// A request from another page (the library) to bring the toolbox forward with
/// files preselected on a specific tab. [token] increments on every request so
/// the toolbox can tell a new request from an unchanged one.
class ToolboxOpenRequest {
  const ToolboxOpenRequest({
    required this.paths,
    required this.tab,
    required this.token,
  });

  final List<String> paths;
  final int tab;
  final int token;
}

/// App-side state for the desktop toolbox: the ffmpeg probe, the job queue and
/// the `tools.*` event stream. Lives across pages so a conversion keeps going
/// while the user browses, and the shell pill reports it.
class ToolsService extends ChangeNotifier {
  ToolsService(this._api, {PlatformToolBridge? platformBridge})
    : _bridge =
          platformBridge ??
          (MethodChannelPlatformToolBridge.isSupportedPlatform
              ? sharedPlatformBridge
              : null);

  final ApiClient _api;
  final PlatformToolBridge? _bridge;
  PlatformToolWorker? _worker;

  List<ToolJob> _jobs = const [];
  bool _jobsLoaded = false;
  String? _jobsError;
  ToolCapabilities? _capabilities;
  String? _capabilitiesError;
  bool _capabilitiesLoading = false;
  bool _started = false;
  bool _disposed = false;
  int _cursor = 0;
  int _openToken = 0;
  ToolboxOpenRequest? _openRequest;
  List<ToolPreset> _customPresets = const [];
  bool _presetsLoaded = false;
  Future<void>? _presetsLoad;
  final Map<String, Completer<ToolJob>> _finishWaiters = {};

  static const _presetPrefsKey = 'toolbox.convertPresets.v1';

  List<ToolJob> get jobs => _jobs;
  ToolboxOpenRequest? get openRequest => _openRequest;
  bool get jobsLoaded => _jobsLoaded;
  String? get jobsError => _jobsError;
  ToolCapabilities? get capabilities => _capabilities;
  String? get capabilitiesError => _capabilitiesError;
  bool get capabilitiesLoading => _capabilitiesLoading;

  /// Built-in recipes followed by the user's saved convert presets.
  List<ToolPreset> get convertPresets => [
    ...builtinConvertPresets,
    ..._customPresets,
  ];

  List<ToolJob> get activeJobs => [
    for (final job in _jobs)
      if (job.isActive) job,
  ];

  /// The shell pill only appears while work is queued or running.
  bool get showsPill => activeJobs.isNotEmpty;

  /// Mean progress of the running jobs, or null when nothing is running yet.
  double? get activeProgress {
    final running = [
      for (final job in _jobs)
        if (job.status == toolStatusRunning) job,
    ];
    if (running.isEmpty) return null;
    return running.fold<double>(0, (sum, job) => sum + job.progress) /
        running.length;
  }

  /// Asks the shell to switch to the toolbox page and the tabs to prefill
  /// [paths]. Safe to call before the toolbox was ever opened.
  void openToolbox({required List<String> paths, required int tab}) {
    final filtered = [
      for (final path in paths)
        if (path.trim().isNotEmpty) path,
    ];
    if (filtered.isEmpty) return;
    _openRequest = ToolboxOpenRequest(
      paths: List.unmodifiable(filtered),
      tab: tab,
      token: ++_openToken,
    );
    _emit();
  }

  /// Starts the event loop once. Safe to call from several pages.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(refreshJobs());
    unawaited(ensurePresetsLoaded());
    unawaited(_eventLoop());
    unawaited(_startNativeWorker());
  }

  /// Mobile builds run jobs through the native codec bridge after registering
  /// capabilities with the core; desktop builds use the core's ffmpeg queue.
  Future<void> _startNativeWorker() async {
    if (_bridge == null) return;
    final ok = await _ensureNativeWorker();
    if (!mountedDisposed) _worker?.start();
    if (ok) unawaited(refreshJobs());
  }

  Future<bool> _ensureNativeWorker() async {
    final bridge = _bridge;
    if (bridge == null) return false;
    final worker = _worker ??= PlatformToolWorker(
      api: _api,
      bridge: bridge,
      onActivity: () {
        if (!mountedDisposed) unawaited(refreshJobs());
      },
    );
    return worker.ensureRegistered();
  }

  bool get mountedDisposed => _disposed;

  /// Reports media metadata through the native bridge on mobile, or through
  /// the core's ffmpeg/ffprobe probe on desktop.
  Future<ToolMediaInfo> inspect(String path) {
    final bridge = _bridge;
    if (bridge != null) return bridge.inspect(path);
    return _api.inspectToolMedia(path);
  }

  /// Copies an Android content URI picked from the system file picker into
  /// app storage so the core and native codecs get a real path.
  Future<String> stageInput(String path) {
    final bridge = _bridge;
    if (bridge == null) return Future.value(path);
    return bridge.stageInput(path);
  }

  Future<void> ensurePresetsLoaded() {
    if (_presetsLoaded) return Future.value();
    return _presetsLoad ??= _loadPresets();
  }

  Future<void> _loadPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_presetPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final loaded = <ToolPreset>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final preset = ToolPreset.fromJson(item.cast<String, dynamic>());
        if (preset.id.isNotEmpty && preset.name.isNotEmpty) loaded.add(preset);
      }
      _customPresets = List.unmodifiable(loaded);
      _emit();
    } catch (_) {
      // Corrupt local preset data should never block the toolbox.
    } finally {
      _presetsLoaded = true;
    }
  }

  Future<ToolPreset> saveConvertPreset({
    required String name,
    required String format,
    required int bitrateKbps,
    required int sampleRate,
    required String channels,
    required String outputDir,
  }) async {
    await ensurePresetsLoaded();
    final preset = ToolPreset(
      id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      format: format,
      bitrateKbps: bitrateKbps,
      sampleRate: sampleRate,
      channels: channels,
      outputDir: outputDir,
      description: '自定义预设',
      custom: true,
    );
    _customPresets = List.unmodifiable([..._customPresets, preset]);
    await _persistPresets();
    _emit();
    return preset;
  }

  Future<void> deleteConvertPreset(String id) async {
    await ensurePresetsLoaded();
    _customPresets = List.unmodifiable([
      for (final preset in _customPresets)
        if (preset.id != id) preset,
    ]);
    await _persistPresets();
    _emit();
  }

  Future<void> _persistPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _presetPrefsKey,
        jsonEncode([for (final preset in _customPresets) preset.toJson()]),
      );
    } catch (_) {
      // Persistence is a convenience; the in-memory preset still applies.
    }
  }

  Future<void> ensureCapabilities({bool refresh = false}) async {
    if (_capabilitiesLoading) return;
    if (_capabilities != null && !refresh) return;
    _capabilitiesLoading = true;
    _capabilitiesError = null;
    _emit();
    unawaited(ensurePresetsLoaded());
    try {
      if (_bridge != null) {
        final ok = await _ensureNativeWorker();
        if (ok) _worker?.start();
      }
      _capabilities = await _api.toolCapabilities(refresh: refresh);
    } catch (error) {
      _capabilitiesError = '$error';
    } finally {
      _capabilitiesLoading = false;
      _emit();
    }
  }

  Future<void> refreshJobs() async {
    try {
      final next = await _api.toolJobs();
      _jobs = next;
      _jobsError = null;
      for (final job in next) {
        _settleWaiter(job);
      }
    } catch (error) {
      _jobsError = '$error';
    } finally {
      _jobsLoaded = true;
      _emit();
    }
  }

  /// Queues jobs and returns what the core accepted and refused.
  Future<ToolEnqueueResult> enqueue(Map<String, dynamic> body) async {
    final result = await _api.enqueueToolJobs(body);
    for (final job in result.jobs) {
      _merge(job);
    }
    _emit();
    return result;
  }

  Future<void> cancel(String id) async {
    await _api.cancelToolJob(id);
    await refreshJobs();
  }

  Future<void> retry(String id) async {
    await _api.retryToolJob(id);
    await refreshJobs();
  }

  Future<void> remove(String id) async {
    await _api.removeToolJob(id);
    await refreshJobs();
  }

  Future<int> clearFinished() async {
    final removed = await _api.clearFinishedToolJobs();
    await refreshJobs();
    return removed;
  }

  /// Completes once the job reaches a terminal state. Used by the trimmer to
  /// play its preview clip when the cut is ready.
  Future<ToolJob> whenFinished(String id) {
    for (final job in _jobs) {
      if (job.id == id && job.isFinished) return Future.value(job);
    }
    return _finishWaiters.putIfAbsent(id, () => Completer<ToolJob>()).future;
  }

  Future<void> _eventLoop() async {
    while (!_disposed) {
      try {
        final result = await _api.recentEvents(
          types: 'tools',
          since: _cursor == 0 ? null : _cursor,
          waitSeconds: 20,
        );
        if (_disposed) return;
        _cursor = result.cursor;
        var changed = false;
        for (final event in result.events) {
          final raw = event.data['job'];
          if (raw is Map) {
            _merge(ToolJob.fromJson(raw.cast<String, dynamic>()));
            changed = true;
          }
        }
        if (changed) _emit();
      } catch (_) {
        if (_disposed) return;
        // A dropped long poll (core restarting) can miss transitions, so
        // resynchronise from the authoritative job list before retrying.
        await Future<void>.delayed(const Duration(seconds: 5));
        if (_disposed) return;
        await refreshJobs();
      }
    }
  }

  void _merge(ToolJob job) {
    final next = [..._jobs];
    final index = next.indexWhere((item) => item.id == job.id);
    if (index >= 0) {
      next[index] = job;
    } else {
      next.insert(0, job);
    }
    _jobs = next;
    _settleWaiter(job);
  }

  void _settleWaiter(ToolJob job) {
    if (!job.isFinished) return;
    final waiter = _finishWaiters.remove(job.id);
    if (waiter != null && !waiter.isCompleted) waiter.complete(job);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _worker?.dispose();
    _worker = null;
    for (final waiter in _finishWaiters.values) {
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('toolbox disposed'));
      }
    }
    _finishWaiters.clear();
    super.dispose();
  }
}
