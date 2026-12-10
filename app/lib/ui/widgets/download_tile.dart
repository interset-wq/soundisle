import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'song_tile.dart';

/// One download task row, shared by the library's 下载 tab and the standalone
/// download center page.
class DownloadTile extends StatelessWidget {
  const DownloadTile({super.key, required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final cover = task.coverPath.isNotEmpty
        ? app.api.localCoverUrl(task.coverPath)
        : app.api.coverUrl(task.cover, source: task.source);
    final status = statusText(task);
    final local = _localSong(app);
    final exported = app.exportedLocations[task.id];
    final exportError = app.exportErrors[task.id];
    return Material(
      color: Colors.transparent,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(14),
        onTap: local == null
            ? null
            : () => playSongList(
                context,
                app.localSongs,
                app.localSongs.indexWhere((e) => e.key == local.key),
              ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  CoverArt(url: cover, size: 50, radius: 11, seed: task.name),
                  if (task.status == 'downloading')
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        value: task.progress == 0 ? null : task.progress,
                        strokeWidth: 2.6,
                        backgroundColor: Colors.black.withValues(alpha: 0.35),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        SourceBadge(
                          name: app.sourceName(task.source),
                          dense: true,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            task.artist.isEmpty
                                ? status
                                : '${task.artist} · $status',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: task.status == 'failed'
                                  ? Colors.redAccent.withValues(alpha: 0.8)
                                  : context.neutral(0.42),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (task.fallback && task.status == 'done') ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 11,
                            color: Colors.amber.withValues(alpha: 0.9),
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              task.actualArtist.isNotEmpty &&
                                      task.actualArtist != task.artist
                                  ? '实际音频来自 ${app.sourceName(task.actualSource)} · ${task.actualArtist}'
                                  : '实际音频来自 ${app.sourceName(task.actualSource)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.amber.withValues(alpha: 0.9),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (task.status == 'downloading') ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: task.progress == 0 ? null : task.progress,
                          minHeight: 3,
                          backgroundColor: context.neutral(0.08),
                        ),
                      ),
                    ],
                    if (task.status == 'done' && exported != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(
                            Icons.folder_rounded,
                            size: 11,
                            color: Color(0xFF54D68C),
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              '已保存到 $exported',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF54D68C),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else if (task.status == 'done' &&
                        exportError != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '保存到系统音乐库失败：$exportError',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.orangeAccent.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (task.repairing)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (task.status == 'done' &&
                  (task.lyricPath.isEmpty || task.coverPath.isEmpty))
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '补全歌词/封面',
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 19),
                  onPressed: () async {
                    try {
                      await app.repairDownloadAssets(task.id);
                      if (context.mounted) showAppSnack(context, '正在补全歌词与封面');
                    } catch (error) {
                      if (context.mounted) showAppSnack(context, '补全失败：$error');
                    }
                  },
                ),
              if (task.status == 'failed')
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '重试',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: () async {
                    try {
                      await app.retryDownload(task.id);
                    } catch (error) {
                      if (context.mounted) showAppSnack(context, '重试失败：$error');
                    }
                  },
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '移除任务',
                icon: Icon(
                  task.status == 'done'
                      ? Icons.check_circle_rounded
                      : Icons.close_rounded,
                  size: task.status == 'done' ? 20 : 18,
                  color: task.status == 'done'
                      ? const Color(0xFF54D68C)
                      : context.neutral(0.35),
                ),
                onPressed: () => app.removeDownload(task.id),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Song? _localSong(AppState app) {
    if (task.path.isEmpty) return null;
    for (final song in app.localSongs) {
      if (song.extra['path'] == task.path) return song;
    }
    return null;
  }
}

/// Human readable state for a task, shared with the download center page.
String statusText(DownloadTask task) {
  if (task.repairing) return '正在补全歌词与封面';
  switch (task.status) {
    case 'waiting':
      return '等待下载';
    case 'downloading':
      return '${(task.progress * 100).toStringAsFixed(0)}%';
    case 'done':
      final assets = [
        if (task.lyricPath.isNotEmpty) '歌词',
        if (task.coverPath.isNotEmpty) '封面',
      ];
      return assets.isEmpty ? '已完成' : '已完成 · ${assets.join(' / ')}';
    case 'failed':
      return task.error.isEmpty ? '下载失败' : '下载失败：${task.error}';
    case 'canceled':
      return '已取消';
    default:
      return task.status;
  }
}
