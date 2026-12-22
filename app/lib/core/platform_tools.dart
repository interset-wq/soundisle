import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'tool_models.dart';

/// Error raised by the platform codec bridge; [code] is one of `canceled`,
/// `corrupt`, `unsupported`, `timeout`, `io` or `missing_plugin`.
class PlatformToolsException implements Exception {
  PlatformToolsException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Native codec bridge used on Android (MediaCodec/MediaMuxer) and iOS
/// (AVFoundation). Desktop builds never instantiate the method channel.
abstract class PlatformToolBridge {
  Future<Map<String, dynamic>?> capabilities();

  Future<ToolMediaInfo> inspect(String path);

  /// Copies a content URI (Android file picker) into app storage and returns a
  /// real path the core can validate and the worker can read.
  Future<String> stageInput(String path);

  Future<List<String>> execute({
    required String id,
    required String kind,
    required String input,
    required String outputPath,
    required Map<String, dynamic> options,
    void Function(double progress)? onProgress,
  });

  Future<void> cancel(String id);

  void dispose();
}

class MethodChannelPlatformToolBridge implements PlatformToolBridge {
  MethodChannelPlatformToolBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.soundisle/tools') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final Map<String, void Function(double)> _progressListeners = {};

  static bool get isSupportedPlatform => Platform.isAndroid || Platform.isIOS;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method != 'progress') return null;
    final raw = call.arguments;
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    final value = (raw['progress'] as num?)?.toDouble() ?? 0;
    _progressListeners[id]?.call(value.clamp(0.0, 0.99));
    return null;
  }

  @override
  Future<Map<String, dynamic>?> capabilities() async {
    if (!isSupportedPlatform) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('capabilities');
      if (raw is! Map) return null;
      return _asMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<ToolMediaInfo> inspect(String path) async {
    try {
      final raw = await _channel.invokeMethod<Object?>('inspect', {
        'path': path,
      });
      if (raw is! Map) {
        throw PlatformToolsException('io', '无法读取媒体信息');
      }
      return ToolMediaInfo.fromJson(_asMap(raw));
    } on MissingPluginException {
      throw PlatformToolsException('missing_plugin', '当前设备没有可用的平台编解码器');
    } on PlatformException catch (error) {
      throw PlatformToolsException(error.code, error.message ?? '无法读取媒体信息');
    }
  }

  @override
  Future<String> stageInput(String path) async {
    if (!isSupportedPlatform || !path.startsWith('content://')) return path;
    try {
      final staged = await _channel.invokeMethod<String>('stageInput', {
        'path': path,
      });
      return (staged == null || staged.trim().isEmpty) ? path : staged;
    } on MissingPluginException {
      return path;
    } on PlatformException catch (error) {
      throw PlatformToolsException('io', error.message ?? '无法读取所选文件');
    }
  }

  @override
  Future<List<String>> execute({
    required String id,
    required String kind,
    required String input,
    required String outputPath,
    required Map<String, dynamic> options,
    void Function(double progress)? onProgress,
  }) async {
    if (onProgress != null) _progressListeners[id] = onProgress;
    try {
      final raw = await _channel.invokeMethod<Object?>('execute', {
        'id': id,
        'kind': kind,
        'input': input,
        'outputPath': outputPath,
        'options': options,
      });
      if (raw is! Map) return const [];
      final notes = raw['notes'];
      if (notes is List) return [for (final item in notes) '$item'];
      return const [];
    } on MissingPluginException {
      throw PlatformToolsException('missing_plugin', '当前设备没有可用的平台编解码器');
    } on PlatformException catch (error) {
      throw PlatformToolsException(error.code, error.message ?? '平台编解码失败');
    } finally {
      _progressListeners.remove(id);
    }
  }

  @override
  Future<void> cancel(String id) async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<Object?>('cancel', {'id': id});
    } catch (_) {
      // Cancel is best effort; the worker still reports the job state.
    }
  }

  @override
  void dispose() {
    _progressListeners.clear();
    _channel.setMethodCallHandler(null);
  }

  static Map<String, dynamic> _asMap(Map<Object?, Object?> raw) {
    final out = <String, dynamic>{};
    raw.forEach((key, value) {
      out['$key'] = _asValue(value);
    });
    return out;
  }

  static dynamic _asValue(Object? value) {
    if (value is Map) return _asMap(value.cast<Object?, Object?>());
    if (value is List) return [for (final item in value) _asValue(item)];
    return value;
  }
}

MethodChannelPlatformToolBridge? _sharedBridge;

/// One bridge instance shared by ToolsService and file-picker staging so the
/// single `app.soundisle/tools` method channel keeps one native call handler.
MethodChannelPlatformToolBridge get sharedPlatformBridge =>
    _sharedBridge ??= MethodChannelPlatformToolBridge();

/// Stages a picked file path; Android content URIs are copied into app
/// storage, other paths pass through unchanged.
Future<String> stagePickedPath(String path) async {
  if (!MethodChannelPlatformToolBridge.isSupportedPlatform ||
      !path.startsWith('content://')) {
    return path;
  }
  try {
    return await sharedPlatformBridge.stageInput(path);
  } on PlatformToolsException {
    return path;
  } catch (_) {
    return path;
  }
}
