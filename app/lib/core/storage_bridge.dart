import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Copies app-private downloads into the shared system music collection.
///
/// The Go core writes files under the app's private data directory, which file
/// managers cannot see. On Android the Kotlin side inserts the file into
/// MediaStore (`Music/Soundisle`), so it also shows up in other music players.
class StorageBridge {
  StorageBridge._();

  static const MethodChannel _channel = MethodChannel('app.soundisle/storage');

  static bool get supported => Platform.isAndroid;

  /// User-facing confirmation shown right after queueing a download.
  static String get queuedMessage =>
      supported ? '已加入下载队列，完成后会自动保存到系统音乐' : '已加入下载队列';

  /// Returns a human readable location such as `Music/Soundisle/Artist - Song.mp3`.
  static Future<String?> exportAudio({
    required String path,
    required String fileName,
    String? mimeType,
  }) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('exportAudio', {
        'path': path,
        'fileName': fileName,
        'mimeType': mimeType ?? mimeForPath(path),
      });
    } on PlatformException catch (error) {
      throw StorageException(error.message ?? '保存到系统音乐库失败');
    } on MissingPluginException {
      return null;
    }
  }

  /// Saves a small UTF-8 document such as a backup JSON into the shared
  /// `Download/Soundisle` folder. Returns a user-facing location such as
  /// `Download/Soundisle/soundisle-backup-....json`.
  static Future<String?> exportDocument({
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('exportDocument', {
        'fileName': fileName,
        'content': content,
        'mimeType': mimeType,
      });
    } on PlatformException catch (error) {
      throw StorageException(error.message ?? '保存文件失败');
    } on MissingPluginException {
      return null;
    }
  }

  /// Restores tracks exported to `Music/Soundisle` (or the legacy
  /// `Music/声屿`) into [dir].
  ///
  /// Only usable on Android: the Kotlin side queries MediaStore (or the public
  /// folder on older releases) and copies matching files back into the app's
  /// private download directory, which is what the Go core scans.
  static Future<ImportSummary?> importExported({required String dir}) async {
    if (!supported) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'importExported',
        {'dir': dir},
      );
      if (result == null) return null;
      return ImportSummary(
        found: (result['found'] as num?)?.toInt() ?? 0,
        imported: (result['imported'] as num?)?.toInt() ?? 0,
        skipped: (result['skipped'] as num?)?.toInt() ?? 0,
        failed: (result['failed'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException catch (error) {
      throw StorageException(error.message ?? '从 Music/Soundisle 导入失败');
    } on MissingPluginException {
      return null;
    }
  }

  /// Opens Android's system document picker for audio files and streams the
  /// selection into [dir] (the app-private library root). Returns null when the
  /// user cancels. iOS uses file_selector instead.
  static Future<Map<String, int>?> pickAndImportAudio({
    required String dir,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'importPickedAudio',
        {'dir': dir},
      );
      if (result == null) return null;
      return {
        'found': (result['found'] as num?)?.toInt() ?? 0,
        'imported': (result['imported'] as num?)?.toInt() ?? 0,
        'skipped': (result['skipped'] as num?)?.toInt() ?? 0,
        'failed': (result['failed'] as num?)?.toInt() ?? 0,
      };
    } on PlatformException catch (error) {
      throw StorageException(error.message ?? '导入音频失败');
    } on MissingPluginException {
      return null;
    }
  }

  static String mimeForPath(String path) {
    switch (p.extension(path).toLowerCase().replaceFirst('.', '')) {
      case 'flac':
        return 'audio/flac';
      case 'm4a':
      case 'mp4':
      case 'aac':
        return 'audio/mp4';
      case 'ogg':
      case 'opus':
        return 'audio/ogg';
      case 'wav':
        return 'audio/wav';
      case 'wma':
        return 'audio/x-ms-wma';
      default:
        return 'audio/mpeg';
    }
  }
}

class StorageException implements Exception {
  StorageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Outcome of [StorageBridge.importExported].
class ImportSummary {
  const ImportSummary({
    required this.found,
    required this.imported,
    required this.skipped,
    required this.failed,
  });

  final int found;
  final int imported;
  final int skipped;
  final int failed;

  String get message {
    if (found == 0) return 'Music/Soundisle 中没有找到歌曲';
    final parts = <String>['导入 $imported 首'];
    if (skipped > 0) parts.add('跳过 $skipped 首（已在库中）');
    if (failed > 0) parts.add('失败 $failed 首');
    return parts.join(' · ');
  }
}
