import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/tool_models.dart';
import '../../core/tools_service.dart';
import '../pages/toolbox/toolbox_common.dart';
import '../theme.dart';
import 'shell_panel.dart';

/// 工具任务浮条: while toolbox jobs are queued or running, a thin bar above the
/// transport shows the count and mean progress. Tapping it opens the queue, so
/// work keeps its visibility after the user has left the toolbox page.
class ToolsPill extends StatelessWidget {
  const ToolsPill({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tools = context.watch<ToolsService>();
    if (!tools.showsPill) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final body = _PillBody(tools: tools, onOpen: onOpen);
        if (constraints.maxWidth < 900) return body;
        return Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: body,
          ),
        );
      },
    );
  }
}

class _PillBody extends StatelessWidget {
  const _PillBody({required this.tools, required this.onOpen});

  final ToolsService tools;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final active = tools.activeJobs;
    final current = active.firstWhere(
      (job) => job.status == toolStatusRunning,
      orElse: () => active.first,
    );
    final progress = tools.activeProgress;
    final queued = active.where((job) => job.status == toolStatusQueued).length;
    final subtitle = current.status == toolStatusRunning
        ? '${toolKindLabel(current.kind)} · ${current.fileName}'
        : '排队中 $queued 项';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: ShellPanel(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.build_circle_rounded,
                      size: 17,
                      color: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '工具任务 ${active.length} 项进行中',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 3,
                            backgroundColor: context.neutral(0.08),
                            valueColor: AlwaysStoppedAnimation(
                              AppColors.accent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.neutral(0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: onOpen,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('查看', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
