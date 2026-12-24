import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import 'storage_bridge.dart';

/// Imports audio files picked from the device into the app's local library.
///
/// The Go core scans the configured download directory, so copied files show
/// up after a normal library rescan without adding a new backend endpoint.
class LocalAudioImport {
  LocalAudioImport._();

  /// Device pickers are available on Android and iOS. Desktop users already
  /// add folders to the library through the native directory dialog.
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  static const Set<String> audioExtensions = {
    '.mp3',
    '.flac',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.wma',
  };

  static const XTypeGroup audioTypeGroup = XTypeGroup(
    label: '音频文件',
    extensions: ['mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'wma'],
    mimeTypes: ['audio/*'],
    uniformTypeIdentifiers: ['public.audio'],
  );

  /// Opens the system picker and copies every selected audio file into
  /// [destinationDir]. Returns null when the picker is cancelled or empty.
  static Future<LocalImportSummary?> pick({
    required String destinationDir,
    Future<List<XFile>> Function()? picker,
  }) async {
    if (picker == null && Platform.isAndroid) {
      final counts = await StorageBridge.pickAndImportAudio(
        dir: destinationDir,
      );
      if (counts == null) return null;
      return LocalImportSummary(
        found: counts['found'] ?? 0,
        imported: counts['imported'] ?? 0,
        skipped: counts['skipped'] ?? 0,
        failed: counts['failed'] ?? 0,
      );
    }
    final files =
        await (picker ??
            () => openFiles(acceptedTypeGroups: const [audioTypeGroup]))();
    if (files.isEmpty) return null;
    return copyFiles(files, destinationDir: destinationDir);
  }

  /// Copies [files] into [destinationDir], staging each file under a
  /// temporary `.import` suffix so an interrupted save never appears as a
  /// truncated song in the local library.
  static Future<LocalImportSummary> copyFiles(
    List<XFile> files, {
    required String destinationDir,
    int maxNameAttempts = 100,
  }) async {
    final destination = Directory(destinationDir);
    await destination.create(recursive: true);

    var imported = 0;
    var skipped = 0;
    var failed = 0;
    for (final file in files) {
      File? staging;
      try {
        final rawName = file.name.trim().isNotEmpty
            ? file.name
            : p.basename(file.path);
        final name = rawName.replaceAll('\\', '/').split('/').last.trim();
        final extension = p.extension(name).toLowerCase();
        if (name.isEmpty || !audioExtensions.contains(extension)) {
          failed++;
          continue;
        }
        final size = await file.length();
        final target = await _resolveTarget(
          destination,
          name,
          size,
          maxNameAttempts,
        );
        if (target == null) {
          skipped++;
          continue;
        }
        staging = File('${target.path}.import');
        if (await staging.exists()) await staging.delete();
        final sink = staging.openWrite();
        try {
          await sink.addStream(file.openRead());
          await sink.flush();
        } finally {
          await sink.close();
        }
        await staging.rename(target.path);
        staging = null;
        imported++;
      } catch (_) {
        failed++;
        if (staging != null) {
          try {
            if (await staging.exists()) await staging.delete();
          } catch (_) {
            // Best-effort cleanup of a failed copy.
          }
        }
      }
    }
    return LocalImportSummary(
      found: files.length,
      imported: imported,
      skipped: skipped,
      failed: failed,
    );
  }

  /// Returns null when an existing file with the same name and byte size is
  /// already in the library.
  static Future<File?> _resolveTarget(
    Directory directory,
    String name,
    int size,
    int maxAttempts,
  ) async {
    final base = p.basenameWithoutExtension(name);
    final extension = p.extension(name);
    for (var index = 0; index < maxAttempts; index++) {
      final fileName = index == 0 ? name : '$base ($index)$extension';
      final candidate = File(p.join(directory.path, fileName));
      if (!await candidate.exists()) return candidate;
      if (await candidate.length() == size) return null;
    }
    throw FileSystemException('同名音频文件过多', name);
  }
}

/// Outcome of [LocalAudioImport.pick] / [LocalAudioImport.copyFiles].
class LocalImportSummary {
  const LocalImportSummary({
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
    if (found == 0) return '没有选择音频文件';
    if (imported == 0 && skipped > 0 && failed == 0) {
      return '所选 $skipped 首已在本地曲库';
    }
    final parts = <String>['已导入 $imported 首'];
    if (skipped > 0) parts.add('跳过 $skipped 首（已在曲库）');
    if (failed > 0) parts.add('失败 $failed 首');
    return parts.join('，');
  }
}
