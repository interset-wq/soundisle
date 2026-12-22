import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../responsive.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'export_flow.dart';
import 'song_table.dart' show formatBytes;
import 'song_tile.dart';

/// One download task row, shared by the library's 下载 tab and the standalone
/// download center page.
///
/// The row is deliberately flat: a 40px thumbnail, one line of identity and one
/// line of state, with progress drawn as a hairline under the row instead of a
/// bar wedged between two text lines. Status glyphs only appear on hover, except
/// for states the user must act on (failed, retryable).
class DownloadTile extends StatefulWidget {
  const DownloadTile({super.key, required this.task});

  final DownloadTask task;

  @override
  State<DownloadTile> createState() => _DownloadTileState();
}

class _DownloadTileState extends State<DownloadTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final app = context.read<AppState>();
    final cover = task.coverPath.isNotEmpty
        ? app.api.localCoverUrl(task.coverPath)
        : app.api.coverUrl(task.cover, source: task.source);
    final local = _localSong(app);
    final exported = app.exportedLocations[task.id];
    final exportError = app.exportErrors[task.id];
    final failed = task.status == 'failed' || task.status == 'canceled';
    final done = task.status == 'done';
    final note = _note(context, app, task, exported, exportError);
    final accent = AppColors.accent;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: local == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: local == null
            ? null
            : () => playSongList(
                context,
                app.localSongs,
                app.localSongs.indexWhere((e) => e.key == local.key),
              ),
        child: Container(
          decoration: BoxDecoration(
            color: _hover ? context.neutral(0.03) : Colors.transparent,
            border: Border(bottom: BorderSide(color: context.neutral(0.04))),
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 6, 8),
                child: Row(
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        CoverArt(
                          url: cover,
                          size: 40,
                          radius: 8,
                          seed: task.name,
                        ),
                        if (task.status == 'downloading')
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.42),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  value: task.progress == 0
                                      ? null
                                      : task.progress,
                                  strokeWidth: 2,
                                  color: accent,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            task.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: failed ? context.neutral(0.55) : null,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            [
                              app.sourceName(task.source),
                              if (task.artist.isNotEmpty) task.artist,
                              statusText(task),
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: failed
                                  ? Colors.redAccent.withValues(alpha: 0.85)
                                  : done
                                  ? context.neutral(0.4)
                                  : context.neutral(0.5),
                            ),
                          ),
                          if (note != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              note.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10, color: note.color),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 132,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (task.repairing)
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else ...[
                            if (done &&
                                (task.lyricPath.isEmpty ||
                                    task.coverPath.isEmpty))
                              _RowIcon(
                                tooltip: '补全歌词/封面',
                                icon: Icons.auto_fix_high_rounded,
                                onTap: () async {
                                  try {
                                    await app.repairDownloadAssets(task.id);
                                    if (context.mounted) {
                                      showAppSnack(context, '正在补全歌词与封面');
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      showAppSnack(context, '补全失败：$error');
                                    }
                                  }
                                },
                              ),
                            if (failed)
                              _RowIcon(
                                tooltip: '重试',
                                icon: Icons.refresh_rounded,
                                onTap: () async {
                                  try {
                                    await app.retryDownload(task.id);
                                  } catch (error) {
                                    if (context.mounted) {
                                      showAppSnack(context, '重试失败：$error');
                                    }
                                  }
                                },
                              ),
                            if (done)
                              _RowIcon(
                                tooltip: '导出到设备',
                                icon: Icons.devices_other_rounded,
                                onTap: () => showExportSheet(
                                  context,
                                  selectors: {
                                    'downloadIds': [task.id],
                                  },
                                  subtitle: '来源：已下载 · ${task.name}',
                                  initialName: task.name,
                                ),
                              ),
                            if (done)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 4),
                                child: Icon(
                                  Icons.check_circle_rounded,
                                  size: 17,
                                  color: Color(0xFF54D68C),
                                ),
                              ),
                            if (_hover ||
                                failed ||
                                isMobilePlatform(context))
                              _RowIcon(
                                tooltip: done ? '移除记录' : '取消并移除',
                                icon: Icons.close_rounded,
                                onTap: () => app.removeDownload(task.id),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (task.status == 'downloading')
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: task.progress == 0 ? null : task.progress,
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    color: accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The one extra line a row may need: where the file went, or why it did not.
  _Note? _note(
    BuildContext context,
    AppState app,
    DownloadTask task,
    String? exported,
    String? exportError,
  ) {
    if (task.status == 'done' && task.transcodeNeeded) {
      final source =
          (task.sourceFormat.isNotEmpty ? task.sourceFormat : task.actualExt)
              .toUpperCase();
      final target = task.requestedFormat.isEmpty
          ? '目标格式'
          : task.requestedFormat.toUpperCase();
      return _Note(
        '格式提示：源文件 $source，需转码为 $target',
        Colors.orangeAccent.withValues(alpha: 0.9),
      );
    }
    if (task.status == 'done' && task.downgraded) {
      final actual =
          (task.sourceFormat.isNotEmpty ? task.sourceFormat : task.actualExt)
              .toUpperCase();
      return _Note('无损档不可用，已降级为 $actual', Colors.amber.withValues(alpha: 0.9));
    }
    if (task.status == 'done' && task.upgraded) {
      return _Note('紧凑档无合适码率，已使用更高码率', Colors.amber.withValues(alpha: 0.9));
    }
    if (task.fallback && task.status == 'done') {
      final who =
          task.actualArtist.isNotEmpty && task.actualArtist != task.artist
          ? ' · ${task.actualArtist}'
          : '';
      return _Note(
        '实际音频来自 ${app.sourceName(task.actualSource)}$who',
        Colors.amber.withValues(alpha: 0.9),
      );
    }
    if (task.status == 'done' && exported != null) {
      return _Note('已保存到 $exported', const Color(0xFF54D68C));
    }
    if (task.status == 'done' && exportError != null) {
      return _Note(
        '保存到系统音乐库失败：$exportError',
        Colors.orangeAccent.withValues(alpha: 0.85),
      );
    }
    return null;
  }

  Song? _localSong(AppState app) {
    if (widget.task.path.isEmpty) return null;
    for (final song in app.localSongs) {
      if (song.extra['path'] == widget.task.path) return song;
    }
    return null;
  }
}

class _Note {
  const _Note(this.text, this.color);

  final String text;
  final Color color;
}

class _RowIcon extends StatelessWidget {
  const _RowIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        radius: 18,
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(icon, size: 17, color: context.neutral(0.45)),
        ),
      ),
    );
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
      final quality = [
        if ((task.actualExt.isNotEmpty ? task.actualExt : task.sourceFormat)
            .isNotEmpty)
          (task.actualExt.isNotEmpty ? task.actualExt : task.sourceFormat)
              .toUpperCase(),
        if (task.actualBitrate > 0) '${task.actualBitrate} kbps',
        if (task.total > 0) formatBytes(task.total),
        if (task.reused) '已存在',
      ];
      final parts = [
        '已完成',
        if (quality.isNotEmpty) quality.join(' · '),
        if (assets.isNotEmpty) assets.join(' / '),
      ];
      return parts.join(' · ');
    case 'failed':
      return task.error.isEmpty ? '下载失败' : '下载失败：${task.error}';
    case 'canceled':
      return '已取消';
    default:
      return task.status;
  }
}
