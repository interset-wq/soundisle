import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/tool_models.dart';
import '../../../core/tools_service.dart';
import '../../theme.dart';
import 'toolbox_common.dart';

/// 任务: the shared queue for every toolbox operation. Work keeps running when
/// the user leaves this tab; the shell pill mirrors the active count.
class JobsTab extends StatefulWidget {
  const JobsTab({super.key});

  @override
  State<JobsTab> createState() => _JobsTabState();
}

class _JobsTabState extends State<JobsTab> {
  String? _notice;
  ToolNoticeTone _noticeTone = ToolNoticeTone.error;
  final Set<String> _acting = {};

  Future<void> _act(String id, Future<void> Function() action) async {
    setState(() {
      _acting.add(id);
      _notice = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = '$error';
      });
    } finally {
      if (mounted) setState(() => _acting.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tools = context.watch<ToolsService>();
    final jobs = tools.jobs;
    final finished = jobs.where((job) => job.isFinished).length;

    if (!tools.jobsLoaded) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  jobs.isEmpty
                      ? '暂无任务'
                      : '共 ${jobs.length} 个任务 · 进行中 ${tools.activeJobs.length}',
                  style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
                ),
              ),
              TextButton(
                onPressed: finished == 0
                    ? null
                    : () => _act('clear', () async {
                        await tools.clearFinished();
                      }),
                child: const Text('清除已完成', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        if (tools.jobsError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: ToolNotice(
              message: '无法读取任务列表：${tools.jobsError}',
              tone: ToolNoticeTone.error,
              actionLabel: '重试',
              onAction: tools.refreshJobs,
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: ToolNotice(message: _notice!, tone: _noticeTone),
          ),
        Expanded(
          child: jobs.isEmpty
              ? const ToolEmptyState(
                  icon: Icons.queue_rounded,
                  title: '还没有任务',
                  message: '在「格式转换」「剪辑」「视频转音频」里提交后，进度会显示在这里。',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                  itemCount: jobs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final job = jobs[index];
                    return _JobCard(
                      job: job,
                      busy: _acting.contains(job.id),
                      onCancel: () => _act(job.id, () => tools.cancel(job.id)),
                      onRetry: () => _act(job.id, () => tools.retry(job.id)),
                      onRemove: () => _act(job.id, () => tools.remove(job.id)),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    required this.busy,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
  });

  final ToolJob job;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final failed = job.status == toolStatusFailed;
    final canceled = job.status == toolStatusCanceled;
    final accent = failed
        ? const Color(0xFFE0644F)
        : job.status == toolStatusDone
        ? AppColors.accent
        : context.neutral(0.5);
    final percent = (job.progress * 100).round();

    return ToolPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(_kindIcon(job.kind), size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${toolKindLabel(job.kind)} · ${toolStatusLabel(job)}'
                      '${job.isActive && job.status == toolStatusRunning ? ' · $percent%' : ''}',
                      style: TextStyle(fontSize: 11, color: accent),
                    ),
                  ],
                ),
              ),
              if (busy)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...[
                if (job.isActive)
                  TextButton(
                    onPressed: onCancel,
                    child: const Text('取消', style: TextStyle(fontSize: 12)),
                  ),
                if (job.canRetry)
                  TextButton(
                    onPressed: onRetry,
                    child: const Text('重试', style: TextStyle(fontSize: 12)),
                  ),
                if (job.isFinished)
                  IconButton(
                    tooltip: '移除记录',
                    onPressed: onRemove,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: context.neutral(0.5),
                    ),
                  ),
              ],
            ],
          ),
          if (job.isActive) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: job.status == toolStatusRunning ? job.progress : null,
                minHeight: 3,
                backgroundColor: context.neutral(0.08),
                valueColor: AlwaysStoppedAnimation(AppColors.accent),
              ),
            ),
          ],
          if (failed || canceled) ...[
            const SizedBox(height: 8),
            Text(
              job.errorKind.isEmpty
                  ? job.error
                  : '${toolErrorKindLabel(job.errorKind)}：${job.error}',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: failed ? accent : context.neutral(0.5),
              ),
            ),
          ],
          if (job.status == toolStatusDone && job.output.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(
              job.output,
              style: TextStyle(fontSize: 11, color: context.neutral(0.5)),
            ),
          ],
          for (final note in job.notes) ...[
            const SizedBox(height: 4),
            Text(
              '· $note',
              style: TextStyle(fontSize: 11, color: context.neutral(0.45)),
            ),
          ],
        ],
      ),
    );
  }

  static IconData _kindIcon(String kind) => switch (kind) {
    'trim' => Icons.content_cut_rounded,
    'extract' => Icons.movie_outlined,
    _ => Icons.swap_horiz_rounded,
  };
}
