import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'common.dart';

/// Picks an `.m3u`/`.m3u8` file, matches it against the library and — if the
/// user confirms — saves the result as a new local playlist.
///
/// The preview step matters: a playlist from another machine usually points at
/// paths that no longer exist, so the dialog says how many tracks matched
/// before creating something half-empty.
Future<void> importM3UAsPlaylist(BuildContext context) async {
  const group = XTypeGroup(
    label: 'M3U 播放列表',
    extensions: ['m3u', 'm3u8'],
    uniformTypeIdentifiers: ['public.m3u-playlist'],
  );
  XFile? file;
  try {
    file = await openFile(acceptedTypeGroups: const [group]);
  } catch (_) {
    // No native picker (or the platform refused it): fall back to typing a
    // path, which is also what a headless setup needs.
    if (!context.mounted) return;
    final typed = await _askPath(context);
    if (typed == null) return;
    file = XFile(typed);
  }
  if (file == null) return;
  if (!context.mounted) return;

  final app = context.read<AppState>();
  M3UImport result;
  try {
    result = await app.api.importM3U(path: file.path);
  } catch (error) {
    if (context.mounted) showAppSnack(context, '导入失败：$error');
    return;
  }
  if (!context.mounted) return;
  await _showPreview(context, app, result);
}

Future<String?> _askPath(BuildContext context) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('导入 m3u 播放列表'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '播放列表文件路径',
          hintText: r'C:\Users\你\Music\我的歌单.m3u8',
        ),
        onSubmitted: (value) => Navigator.pop(dialog, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, controller.text.trim()),
          child: const Text('读取'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result == null || result.isEmpty ? null : result;
}

Future<void> _showPreview(
  BuildContext context,
  AppState app,
  M3UImport result,
) async {
  final controller = TextEditingController(text: result.name);
  final missing = result.missing;
  final created = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('导入播放列表'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '歌单名称'),
          ),
          const SizedBox(height: 14),
          Text(
            '匹配到 ${result.matched.length} 首'
            '${result.online > 0 ? '，另有 ${result.online} 个在线链接被跳过' : ''}',
            style: TextStyle(fontSize: 12.5, color: context.neutral(0.7)),
          ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '本地找不到 ${missing.length} 个文件：',
              style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
            ),
            const SizedBox(height: 4),
            for (final path in missing.take(4))
              Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: context.neutral(0.38)),
              ),
            if (missing.length > 4)
              Text(
                '…还有 ${missing.length - 4} 个',
                style: TextStyle(fontSize: 11, color: context.neutral(0.38)),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: result.matched.isEmpty
              ? null
              : () => Navigator.pop(dialog, true),
          child: const Text('创建歌单'),
        ),
      ],
    ),
  );
  if (created != true || !context.mounted) {
    controller.dispose();
    return;
  }
  final name = controller.text.trim().isEmpty
      ? result.name
      : controller.text.trim();
  controller.dispose();
  try {
    final collection = await app.createCollection(name);
    await app.addToCollection(collection.id, result.matched);
    if (context.mounted) {
      showAppSnack(context, '已创建「${collection.name}」，收录 ${result.matched.length} 首');
    }
  } catch (error) {
    if (context.mounted) showAppSnack(context, '创建歌单失败：$error');
  }
}