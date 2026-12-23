import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'storage_bridge.dart';

const XTypeGroup _backupTypeGroup = XTypeGroup(
  label: 'Soundisle 备份',
  extensions: ['json'],
  mimeTypes: ['application/json'],
  uniformTypeIdentifiers: ['public.json'],
);

bool get _isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Saves [json] as [fileName] in a place the user can find again.
///
/// Returns the user-facing location, or null when the user cancelled a save
/// dialog. Android writes into `Download/Soundisle` through MediaStore, iOS
/// writes into the app Documents folder exposed in the Files app, and desktop
/// platforms show the native save dialog.
Future<String?> saveBackupFile(String json, String fileName) async {
  if (Platform.isAndroid) {
    final location = await StorageBridge.exportDocument(
      fileName: fileName,
      content: json,
    );
    if (location != null) return location;
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString(json, flush: true);
    return file.path;
  }
  if (Platform.isIOS) {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString(json, flush: true);
    return '「文件」App / 声屿 / $fileName';
  }
  if (_isDesktop) {
    final location = await getSaveLocation(
      suggestedName: fileName,
      acceptedTypeGroups: const [_backupTypeGroup],
    );
    if (location == null) return null;
    await File(location.path).writeAsString(json, flush: true);
    return location.path;
  }
  final dir = await getApplicationDocumentsDirectory();
  final file = File(p.join(dir.path, fileName));
  await file.writeAsString(json, flush: true);
  return file.path;
}

/// Opens the native file picker and returns the selected JSON text.
/// Returns null when the user cancelled.
Future<String?> pickBackupText() async {
  final file = await openFile(acceptedTypeGroups: const [_backupTypeGroup]);
  if (file == null) return null;
  return file.readAsString();
}
