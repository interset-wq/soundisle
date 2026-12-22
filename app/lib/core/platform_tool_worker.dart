import 'dart:async';
import 'dart:io';

import 'api_client.dart';
import 'platform_tools.dart';
import 'tool_models.dart';

/// In-app worker that registers the native codec engine and executes jobs
/// claimed from the core queue. It runs on the Flutter side because Android
/// MediaCodec and iOS AVFoundation are only reachable through platform
/// channels; the core keeps persistence, ordering and tools.* events.
class PlatformToolWorker {
  PlatformToolWorker({
    required this.api,
    required this.bridge,
    this.onActivity,
    this.pollInterval = const Duration(milliseconds: 400),
  });

  final ApiClient api;
  final PlatformToolBridge bridge;
  final void Function()? onActivity;
  final Duration pollInterval;

  bool _started = false;
  bool _disposed = false;
  bool _registered = false;
  Future<bool>? _registering;

  bool get registered => _registered;
  bool get disposed => _disposed;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    unawaited(_run());
  }

  /// Registers the platform capability report with the core. Safe to call
  /// repeatedly; concurrent calls share one attempt.
  Future<bool> ensureRegistered() {
    if (_registered) return Future.value(true);
    return _registering ??= _doRegister().whenComplete(() {
      _registering = null;
    });
  }

  Future<bool> _doRegister() async {
    try {
      final capabilities = await bridge.capabilities();
      if (capabilities == null || _disposed) return false;
      await api.registerToolRuntime(capabilities);
      if (_disposed) return false;
      _registered = true;
      onActivity?.call();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _run() async {
    while (!_disposed) {
      if (!_registered) {
        final ok = await ensureRegistered();
        if (!ok) {
          await _pause(const Duration(seconds: 2));
          continue;
        }
      }
      Map<String, dynamic>? claim;
      try {
        claim = await api.claimNextToolJob();
      } catch (_) {
        claim = null;
      }
      if (_disposed) return;
      if (claim == null) {
        await _pause(pollInterval);
        continue;
      }
      final rawJob = claim['job'];
      final outputPath = '${claim['outputPath'] ?? ''}';
      if (rawJob is! Map || outputPath.isEmpty) {
        await _pause(pollInterval);
        continue;
      }
      final job = ToolJob.fromJson(rawJob.cast<String, dynamic>());
      await _runJob(job, outputPath);
    }
  }

  Future<void> _runJob(ToolJob job, String outputPath) async {
    var cancelSent = false;
    var polling = false;
    var lastProgressSent = DateTime.fromMillisecondsSinceEpoch(0);
    var sendingProgress = false;

    Future<void> requestCancel() async {
      if (cancelSent || _disposed) return;
      cancelSent = true;
      await bridge.cancel(job.id);
    }

    Future<void> reportProgress(double value) async {
      if (sendingProgress || _disposed) return;
      final now = DateTime.now();
      if (now.difference(lastProgressSent) <
          const Duration(milliseconds: 250)) {
        return;
      }
      lastProgressSent = now;
      sendingProgress = true;
      try {
        final latest = await api.reportToolProgress(
          job.id,
          value.clamp(0.0, 0.99),
        );
        if (latest.cancelRequested || latest.status == toolStatusCanceled) {
          await requestCancel();
        }
      } catch (error) {
        if (error is ApiException && error.status == 404) {
          await requestCancel();
        }
      } finally {
        sendingProgress = false;
      }
    }

    final cancelPoller = Timer.periodic(const Duration(milliseconds: 350), (
      _,
    ) async {
      if (polling || cancelSent || _disposed) return;
      polling = true;
      try {
        final latest = await api.fetchToolJob(job.id);
        if (latest.cancelRequested || latest.status == toolStatusCanceled) {
          await requestCancel();
        }
      } catch (error) {
        if (error is ApiException && error.status == 404) {
          await requestCancel();
        }
      } finally {
        polling = false;
      }
    });

    try {
      final notes = await bridge.execute(
        id: job.id,
        kind: job.kind,
        input: job.input,
        outputPath: outputPath,
        options: job.options,
        onProgress: (value) {
          unawaited(reportProgress(value));
        },
      );
      cancelPoller.cancel();
      final finished = await api.completeToolJob(
        job.id,
        output: outputPath,
        notes: notes,
      );
      if (finished.status != toolStatusDone) {
        await _removeIfExists(outputPath);
      }
    } catch (error) {
      cancelPoller.cancel();
      final kind = error is PlatformToolsException ? error.code : 'io';
      final message = error is PlatformToolsException
          ? error.message
          : '$error';
      await _removeIfExists(outputPath);
      try {
        await api.failToolJob(job.id, errorKind: kind, error: message);
      } catch (_) {
        // The job may have been removed while running; nothing left to report.
      }
    } finally {
      cancelPoller.cancel();
      onActivity?.call();
    }
  }

  Future<void> _removeIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort cleanup of a unique, partial output file.
    }
  }

  Future<void> _pause(Duration duration) async {
    if (_disposed) return;
    await Future<void>.delayed(duration);
  }

  void dispose() {
    _disposed = true;
    bridge.dispose();
  }
}
