import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/platform_actions.dart';
import '../theme.dart';
import 'common.dart';

/// Exports [songs] as an extended M3U playlist and reports where it went.
///
/// The confirmation is a small dialog rather than a snackbar: the useful piece
/// of information is the absolute path (the file lives in the app data folder,
/// not next to the music), and it has to be selectable so the user can paste it
/// into another player.
Future<void> exportSongsAsM3U(
  BuildContext context, {
  required String name,
  required List<Song> songs,
}) async {
  if (songs.isEmpty) {
    showAppSnack(context, '这个列表里没有歌曲');
    return;
  }
  final app = context.read<AppState>();
  M3UExport result;
  try {
    result = await app.api.exportM3U(name: name, songs: songs);
  } catch (error) {
    if (context.mounted) showAppSnack(context, '导出失败：$error');
    return;
  }
  if (!context.mounted) return;
  final skipped = result.skipped > 0
      ? '\n有 ${result.skipped} 首没有文件路径或链接，已跳过。'
      : '';
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('已导出 ${result.written} 首'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            result.path,
            style: TextStyle(fontSize: 12, color: context.neutral(0.62)),
          ),
          if (skipped.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                skipped.trim(),
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            'UTF-8 编码的 .m3u8，可以直接丢给 foobar2000、VLC 或 MP2。',
            style: TextStyle(
              fontSize: 11,
              height: 1.5,
              color: context.neutral(0.38),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: result.path));
            if (dialog.mounted) Navigator.pop(dialog);
          },
          child: const Text('复制路径'),
        ),
        if (canOpenDirectories)
          TextButton(
            onPressed: () {
              Navigator.pop(dialog);
              openInFileManager(context, result.dir);
            },
            child: const Text('打开文件夹'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('好'),
        ),
      ],
    ),
  );
}