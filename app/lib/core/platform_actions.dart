import 'dart:io';

/// Desktop platforms where the app can reveal folders in the system file
/// manager. Phones and tablets use the share/import flow instead.
bool get canOpenDirectories =>
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

/// Opens [path] in the platform file manager, creating it when missing so the
/// user can drop music files in and rescan the library.
///
/// Returns `false` when the platform has no file manager integration or the
/// launch command failed.
Future<bool> openDirectory(String path) async {
  if (!canOpenDirectories) return false;
  final trimmed = path.trim();
  if (trimmed.isEmpty) return false;
  try {
    final directory = Directory(trimmed);
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final target = directory.absolute.path;
    if (Platform.isLinux) {
      final result = await Process.run('xdg-open', [target]);
      return result.exitCode == 0;
    }
    if (Platform.isWindows) {
      await Process.run('explorer', [target]);
      return true;
    }
    if (Platform.isMacOS) {
      final result = await Process.run('open', [target]);
      return result.exitCode == 0;
    }
  } catch (_) {
    // Fall through to the failure result below.
  }
  return false;
}
