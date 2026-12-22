import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/platform_actions.dart';
import '../widgets/common.dart';
import '../widgets/download_tile.dart';
import '../widgets/export_flow.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_table.dart';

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
    final tasks = app.downloads;
    final active = tasks
        .where(
          (e) =>
              e.status == 'waiting' || e.status == 'downloading' || e.repairing,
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
        PagePill(
          label: switch (filter) {
            _DownloadFilter.all => '全部',
            _DownloadFilter.active => '进行中',
            _DownloadFilter.done => '已完成',
            _DownloadFilter.failed => '失败',
          },
          count: switch (filter) {
            _DownloadFilter.all => tasks.length,
            _DownloadFilter.active => active.length,
            _DownloadFilter.done => done.length,
            _DownloadFilter.failed => failed.length,
          },
          selected: filter == _filter,
          onTap: () => setState(() => _filter = filter),
        ),
    ];
    final summary = [
      '${tasks.length} 个任务',
      '已完成 ${done.length}',
      if (failed.isNotEmpty) '失败 ${failed.length}',
      if (doneBytes > 0) '约 ${formatBytes(doneBytes)}',
    ].join(' · ');
    return PageScaffold(
      title: '下载中心',
      subtitle: summary,
      scrollHeader: true,
      actions: [
        if (done.isNotEmpty)
          HeadAction(
            tooltip: '导出已下载音乐到设备',
            icon: Icons.devices_other_rounded,
            onTap: () => showExportSheet(
              context,
              selectors: const {'downloads': true},
              subtitle: '来源：已下载 ${done.length} 首',
              initialName: '已下载音乐',
            ),
          ),
        if (done.isNotEmpty || failed.isNotEmpty)
          HeadAction(
            tooltip: '清除已结束的记录',
            icon: Icons.delete_sweep_outlined,
            onTap: () async {
              final removed = await app.clearFinishedDownloads();
              if (context.mounted && removed > 0) {
                showAppSnack(context, '已清除 $removed 条下载记录');
              }
            },
          ),
        if (canOpenDirectories)
          HeadAction(
            tooltip: '在文件管理器中打开下载目录',
            icon: Icons.folder_open_rounded,
            onTap: () => openInFileManager(context, app.settings.downloadDir),
          ),
        if (missingAssets > 0)
          HeadAction(
            tooltip: '补全全部歌词/封面',
            icon: Icons.auto_fix_high_rounded,
            onTap: () async {
              try {
                final queued = await app.repairMissingDownloadAssets();
                if (context.mounted) {
                  showAppSnack(
                    context,
                    queued == 0 ? '没有需要补全的任务' : '正在补全 $queued 个任务的歌词与封面',
                  );
                }
              } catch (error) {
                if (context.mounted) showAppSnack(context, '补全失败：$error');
              }
            },
          ),
      ],
      toolbar: Wrap(spacing: 8, runSpacing: 6, children: filterChips),
      child: RefreshIndicator(
        onRefresh: app.refreshDownloads,
        child: Column(
          children: [
            Expanded(
              child: visible.isEmpty
                  ? EmptyState(
                      icon: Icons.download_for_offline_outlined,
                      title: tasks.isEmpty ? '暂无下载任务' : '该状态暂无任务',
                      subtitle: tasks.isEmpty ? '歌曲、专辑和歌单都可以一键下载到本地' : null,
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 2),
                      itemBuilder: (context, index) =>
                          DownloadTile(task: visible[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
