import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/tools_service.dart';
import '../theme.dart';
import 'common.dart';

/// Absolute local paths of [songs], skipping entries without a file on disk.
List<String> localToolboxPaths(Iterable<Song> songs) {
  final seen = <String>{};
  final paths = <String>[];
  for (final song in songs) {
    final extra = (song.extra['path'] ?? '').trim();
    final path = extra.isNotEmpty ? extra : song.link.trim();
    if (path.isEmpty || !seen.add(path)) continue;
    paths.add(path);
  }
  return paths;
}

/// Desktop action sheet shared by the library batch bar and the single-song
/// menu. Picks a toolbox tab, hands the paths to [ToolsService.openToolbox]
/// and lets the shell switch to the toolbox page with the files prefilled.
Future<void> showLocalToolboxSheet(
  BuildContext context,
  List<String> paths, {
  VoidCallback? onChoose,
}) async {
  if (paths.isEmpty) {
    showAppSnack(context, '选中的歌曲没有本地文件');
    return;
  }
  final choice = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _LocalToolboxSheet(paths: paths),
  );
  if (choice == null || !context.mounted) return;
  onChoose?.call();
  context.read<ToolsService>().openToolbox(paths: paths, tab: choice);
}

class _LocalToolboxSheet extends StatelessWidget {
  const _LocalToolboxSheet({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    final single = paths.length == 1;
    final subtitle = single
        ? paths.first.replaceAll('\\', '/').split('/').last
        : '已选 ${paths.length} 首本地歌曲';
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.auto_fix_high_rounded,
                    color: AppColors.accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '用工具箱处理',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.neutral(0.48),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 15,
                    color: context.neutral(0.5),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '输出为新文件，默认写入音乐库的 Soundisle/Toolbox，原文件不会被修改。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: context.neutral(0.55),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            _ToolboxActionTile(
              icon: Icons.swap_horiz_rounded,
              title: '格式转换',
              subtitle: 'MP3 / M4A / FLAC / WAV / OGG，可选码率、采样率与声道',
              onTap: () => Navigator.pop(context, 0),
            ),
            _ToolboxActionTile(
              icon: Icons.translate_rounded,
              title: '编码修复',
              subtitle: '修复乱码文件名、.lrc 编码与本地标签，先预览再应用并可回滚',
              onTap: () => Navigator.pop(context, 1),
            ),
            _ToolboxActionTile(
              icon: Icons.content_cut_rounded,
              title: '剪辑',
              subtitle: single ? '设置选区与淡入淡出，按采样精度切割' : '一次只能剪辑一个文件',
              enabled: single,
              onTap: single ? () => Navigator.pop(context, 2) : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolboxActionTile extends StatelessWidget {
  const _ToolboxActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final muted = context.neutral(0.35);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          mouseCursor: enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.subtleBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: (enabled ? AppColors.accent : muted).withValues(
                      alpha: 0.12,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 19,
                    color: enabled ? AppColors.accent : muted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: enabled ? null : muted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.3,
                          color: context.neutral(enabled ? 0.48 : 0.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: enabled ? context.neutral(0.4) : muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
