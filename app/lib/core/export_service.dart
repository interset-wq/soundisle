import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'background_work.dart';
import 'export_models.dart';

/// App-side state for device exports: preset list (with live encoder
/// availability), persistent job list and the `export.*` event stream. Pages
/// and the export flow share this service so progress and custom presets stay
/// synchronized.
class ExportService extends ChangeNotifier {
  ExportService(this._api);

  final ApiClient _api;

  List<ExportJob> _jobs = const [];
  List<ExportPreset> _presets = const [];
  bool _jobsLoaded = false;
  bool _presetsLoaded = false;
  bool _presetsLoading = false;
  String? _jobsError;
  String? _presetsError;
  bool _started = false;
  bool _disposed = false;
  int _cursor = 0;

  List<ExportJob> get jobs => _jobs;
  List<ExportPreset> get presets => _presets;
  bool get jobsLoaded => _jobsLoaded;
  bool get presetsLoaded => _presetsLoaded;
  bool get presetsLoading => _presetsLoading;
  String? get jobsError => _jobsError;
  String? get presetsError => _presetsError;

  List<ExportJob> get activeJobs => [
    for (final job in _jobs)
      if (job.isActive) job,
  ];

  ExportJob? jobById(String id) {
    for (final job in _jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  void start() {
    if (_started) return;
    _started = true;
    unawaited(refreshJobs());
    unawaited(ensurePresets());
    unawaited(_eventLoop());
  }

  Future<void> ensurePresets({bool refresh = false}) async {
    if (_presetsLoaded && !refresh) return;
    if (_presetsLoading) return;
    _presetsLoading = true;
    _presetsError = null;
    _emit();
    try {
      _presets = await _api.fetchExportPresets(refresh: refresh);
      _presetsLoaded = true;
    } catch (error) {
      _presetsError = '$error';
    } finally {
      _presetsLoading = false;
      _emit();
    }
  }

  Future<void> refreshJobs() async {
    try {
      final next = await _api.exportJobs();
      _jobs = List.unmodifiable(next);
      _jobsError = null;
    } catch (error) {
      _jobsError = '$error';
    } finally {
      _jobsLoaded = true;
      _syncBackgroundWork();
      _emit();
    }
  }

  Future<ExportJob> refreshJob(String id) async {
    final job = await _api.exportJob(id);
    _mergeJob(job);
    _emit();
    return job;
  }

  Future<ExportJob> previewExport(Map<String, dynamic> body) async {
    return _api.previewExport(body);
  }

  Future<ExportJob> createExport(Map<String, dynamic> body) async {
    final job = await _api.createExport(body);
    _mergeJob(job);
    _emit();
    return job;
  }

  Future<ExportJob> cancelExport(String id) async {
    final job = await _api.cancelExport(id);
    _mergeJob(job);
    _emit();
    return job;
  }

  Future<ExportJob> retryExport(String id) async {
    final job = await _api.retryExport(id);
    _mergeJob(job);
    _emit();
    return job;
  }

  /// Polls one job until it reaches a terminal state, merging every snapshot
  /// into [jobs] so listeners see per-item progress and can cancel/retry.
  Future<ExportJob> waitForJob(
    String id, {
    Duration timeout = const Duration(minutes: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!_disposed) {
      final job = await refreshJob(id);
      if (job.isTerminal) return job;
      if (DateTime.now().isAfter(deadline)) return job;
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    return jobById(id) ??
        ExportJob(
          id: id,
          status: 'failed',
          options: const ExportOptions(),
          destination: '',
          summary: const ExportSummary(),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
  }

  Future<ExportPreset> saveCustomPreset({
    required String name,
    required ExportPreset base,
    required int bitrate,
    required String layout,
    required bool embedCover,
    required bool sidecarLyrics,
    required bool playlistFile,
  }) async {
    final preset = ExportPreset(
      id: '',
      name: name.trim(),
      description: '自定义导出预设',
      format: base.format,
      lossy: base.lossy,
      qualityProfile: base.qualityProfile,
      bitrateDefault: base.lossy ? bitrate : 0,
      bitrateOptions: base.lossy ? [bitrate] : const [],
      sampleRate: base.sampleRate,
      channels: base.channels,
      tagVersion: base.tagVersion,
      embedCover: embedCover,
      sidecarLyrics: sidecarLyrics,
      playlistFile: playlistFile,
      layout: layout,
      filenameTemplate: base.filenameTemplate,
      universal: base.universal,
      warning: base.warning,
      custom: true,
    );
    final saved = await _api.saveExportPreset(preset);
    _presets = List.unmodifiable([
      for (final item in _presets)
        if (item.id != saved.id) item,
      saved,
    ]);
    _presetsLoaded = true;
    _emit();
    return saved;
  }

  Future<void> deleteCustomPreset(String id) async {
    await _api.deleteExportPreset(id);
    _presets = List.unmodifiable([
      for (final item in _presets)
        if (item.id != id) item,
    ]);
    _emit();
  }

  Future<void> _eventLoop() async {
    while (!_disposed) {
      try {
        final result = await _api.recentEvents(
          types: 'export',
          since: _cursor == 0 ? null : _cursor,
          waitSeconds: 20,
        );
        if (_disposed) return;
        _cursor = result.cursor;
        var changed = false;
        for (final event in result.events) {
          final raw = event.data['job'];
          if (raw is Map) {
            _mergeJob(ExportJob.fromJson(raw.cast<String, dynamic>()));
            changed = true;
          }
        }
        if (changed) _emit();
      } catch (_) {
        if (_disposed) return;
        await Future<void>.delayed(const Duration(seconds: 5));
        if (_disposed) return;
        await refreshJobs();
      }
    }
  }

  void _mergeJob(ExportJob job) {
    if (job.id.isEmpty) return;
    final next = [..._jobs];
    final index = next.indexWhere((item) => item.id == job.id);
    if (index >= 0) {
      next[index] = job;
    } else {
      next.insert(0, job);
    }
    next.sort((a, b) {
      final at = a.updatedAt?.millisecondsSinceEpoch ?? 0;
      final bt = b.updatedAt?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });
    _jobs = List.unmodifiable(next);
    _jobsLoaded = true;
    _syncBackgroundWork();
  }

  void _syncBackgroundWork() {
    final active = activeJobs.length;
    unawaited(
      BackgroundWorkService.setExportsActive(
        active,
        detail: active > 0 ? '$active 个导出任务进行中，可返回应用查看进度' : null,
      ),
    );
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(BackgroundWorkService.setExportsActive(0));
    super.dispose();
  }
}
