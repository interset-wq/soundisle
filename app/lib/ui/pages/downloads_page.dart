import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/player_controller.dart';
import '../../core/platform_actions.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/download_tile.dart';
import '../widgets/mini_player.dart';

/// Standalone download center: summary, status filters and the full task
/// list. The library's 下载 tab keeps working in parallel.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

enum _DownloadFilter { all, active, done, failed }

class _DownloadsPageState extends State<DownloadsPage> {
  _DownloadFilter _filter = _DownloadFilter.all;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final tasks = app.downloads;
    final active = tasks
        .where(
          (e) =>
              e.status == 'waiting' ||
              e.status == 'downloading' ||
              e.repairing,
        )
        .toList();
    final done = tasks.where((e) => e.status == 'done').toList();
    final failed = tasks
        .where((e) => e.status == 'failed' || e.status == 'canceled')
        .toList();
    final doneBytes = done.fold<int>(0, (sum, e) => sum + e.total);
    final visible = switch (_filter) {
      _DownloadFilter.all => tasks,
      _DownloadFilter.active => active,
      _DownloadFilter.done => done,
      _DownloadFilter.failed => failed,
    };
    final missingAssets = tasks
        .where(
          (e) =>
              e.status == 'done' &&
              !e.repairing &&
              (e.lyricPath.isEmpty || e.coverPath.isEmpty),
        )
        .length;
    final filterChips = [
      for (final filter in _DownloadFilter.values)
        ChoiceChip(
          label: Text(
            '${switch (filter) {
              _DownloadFilter.all => '全部',
              _DownloadFilter.active => '进行中',
              _DownloadFilter.done => '已完成',
              _DownloadFilter.failed => '失败',
            }} ${switch (filter) {
              _DownloadFilter.all => tasks.length,
              _DownloadFilter.active => active.length,
              _DownloadFilter.done => done.length,
              _DownloadFilter.failed => failed.length,
            }}',
          ),
          selected: filter == _filter,
          showCheckmark: false,
          labelStyle: TextStyle(
            fontSize: 12,
            fontWeight: filter == _filter ? FontWeight.w700 : FontWeight.w500,
            color: filter == _filter ? context.invertedFill : context.neutral(0.55),
          ),
          selectedColor: AppColors.accent.withValues(alpha: 0.25),
          backgroundColor: context.neutral(0.05),
          side: BorderSide.none,
          onSelected: (_) => setState(() => _filter = filter),
        ),
    ];
    return Scaffold(
      bottomNavigationBar: player.hasSong
          ? const SafeArea(top: false, child: MiniPlayer())
          : null,
      appBar: AppBar(
        title: const Text('下载中心', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (canOpenDirectories)
            IconButton(
              tooltip: '在文件管理器中打开下载目录',
              icon: const Icon(Icons.folder_open_rounded, size: 21),
              onPressed: () =>
                  openInFileManager(context, app.settings.downloadDir),
            ),
          if (missingAssets > 0)
            IconButton(
              tooltip: '补全全部歌词/封面',
              icon: const Icon(Icons.auto_fix_high_rounded, size: 21),
              onPressed: () async {
                try {
                  final queued = await app.repairMissingDownloadAssets();
                  if (context.mounted) {
                    showAppSnack(
                      context,
                      queued == 0
                          ? '没有需要补全的任务'
                          : '正在补全 $queued 个任务的歌词与封面',
                    );
                  }
                } catch (error) {
                  if (context.mounted) showAppSnack(context, '补全失败：$error');
                }
              },
            ),
        ],
      ),
      body: ContentFrame(
        maxWidth: kListMaxWidth,
        child: RefreshIndicator(
          onRefresh: app.refreshDownloads,
          child: Column(
            children: [
              _SummaryCard(
                activeCount: active.length,
                doneCount: done.length,
                failedCount: failed.length,
                doneBytes: doneBytes,
                onClearFinished: () async {
                  final removed = await app.clearFinishedDownloads();
                  if (context.mounted && removed > 0) {
                    showAppSnack(context, '已清除 $removed 条下载记录');
                  }
                },
              ),
              if (MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: filterChips,
                  ),
                )
              else
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: filterChips.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, index) => filterChips[index],
                  ),
                ),
              const SizedBox(height: 6),
              Expanded(
                child: visible.isEmpty
                    ? EmptyState(
                        icon: Icons.download_for_offline_outlined,
                        title: tasks.isEmpty ? '暂无下载任务' : '该状态暂无任务',
                        subtitle: tasks.isEmpty
                            ? '歌曲、专辑和歌单都可以一键下载到本地'
                            : null,
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 2),
                        itemBuilder: (context, index) =>
                            DownloadTile(task: visible[index]),
                      ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.activeCount,
    required this.doneCount,
    required this.failedCount,
    required this.doneBytes,
    required this.onClearFinished,
  });

  final int activeCount;
  final int doneCount;
  final int failedCount;
  final int doneBytes;
  final VoidCallback onClearFinished;

  @override
  Widget build(BuildContext context) {
    final finished = doneCount + failedCount;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: context.neutral(0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              activeCount > 0
                  ? Icons.downloading_rounded
                  : Icons.download_done_rounded,
              size: 21,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  activeCount > 0
                      ? '正在下载 $activeCount 个任务'
                      : '下载已全部完成',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$doneCount 首已完成${failedCount > 0 ? ' · $failedCount 个失败' : ''}'
                  '${doneBytes > 0 ? ' · 约 ${_fmtBytes(doneBytes)}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: context.neutral(0.45)),
                ),
              ],
            ),
          ),
          if (finished > 0)
            TextButton(
              onPressed: onClearFinished,
              child: const Text('清除记录', style: TextStyle(fontSize: 11.5)),
            ),
        ],
      ),
    );
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}
