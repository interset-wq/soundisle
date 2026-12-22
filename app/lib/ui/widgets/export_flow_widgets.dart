part of 'export_flow.dart';

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ExportPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = preset.available && onTap != null;
    final accent = preset.universal ? AppColors.accent : AppColors.accentAlt;
    final borderColor = selected
        ? accent
        : enabled
        ? context.subtleBorder
        : context.neutral(0.12);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 330),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.13)
              : Theme.of(context).colorScheme.surfaceContainerHigh
                    .withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: selected ? 1.4 : 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              preset.universal
                  ? Icons.usb_rounded
                  : preset.format == 'flac'
                  ? Icons.high_quality_rounded
                  : Icons.audio_file_rounded,
              size: 17,
              color: enabled ? accent : context.neutral(0.28),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    preset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: enabled ? null : context.neutral(0.35),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    !preset.available
                        ? (preset.reason.isEmpty ? '不可用' : preset.reason)
                        : preset.lossy
                        ? '${preset.format.toUpperCase()} · ${preset.bitrateDefault} kbps${preset.custom ? ' · 自定义' : ''}'
                        : '${preset.format.toUpperCase()} · 无损${preset.custom ? ' · 自定义' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: selected ? accent : context.neutral(0.42),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFC857).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFFFC857).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: Color(0xFFFFB020),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFFFFD98A)
                    : const Color(0xFF8A5A00),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SwitchListTile.adaptive(
        dense: true,
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: Text(
          title,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 10.5, color: context.neutral(0.45)),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

class _SourcePicker extends StatelessWidget {
  const _SourcePicker({
    required this.app,
    required this.sourceKind,
    required this.collectionId,
    required this.onSource,
    required this.onCollection,
  });

  final AppState app;
  final String sourceKind;
  final String collectionId;
  final ValueChanged<String> onSource;
  final ValueChanged<String> onCollection;

  @override
  Widget build(BuildContext context) {
    final choices = <(String, String, IconData)>[
      ('library', '本地曲库', Icons.library_music_rounded),
      ('downloads', '已下载', Icons.download_done_rounded),
      ('queue', '当前队列', Icons.queue_music_rounded),
      ('history', '最近播放', Icons.history_rounded),
      if (app.collections.isNotEmpty)
        ('playlist', '本地歌单', Icons.playlist_play_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '选择导出内容',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final choice in choices)
                PagePill(
                  label: choice.$2,
                  selected: sourceKind == choice.$1,
                  onTap: () => onSource(choice.$1),
                ),
            ],
          ),
          if (sourceKind == 'playlist') ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: collectionId.isEmpty ? null : collectionId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '选择本地歌单/收藏',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: [
                for (final collection in app.collections)
                  DropdownMenuItem(
                    value: collection.id,
                    child: Text(
                      '${collection.name}（${collection.songs.length} 首）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onCollection(value);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _PlanView extends StatelessWidget {
  const _PlanView({
    required this.plan,
    required this.sourceSummary,
    required this.canPreview,
    required this.planning,
  });

  final ExportJob? plan;
  final String sourceSummary;
  final bool canPreview;
  final bool planning;

  @override
  Widget build(BuildContext context) {
    if (planning && plan == null) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text(
            '正在解析歌曲并估算大小…',
            style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
          ),
        ],
      );
    }
    if (plan == null) {
      return Text(
        canPreview ? '正在准备导出计划，或点击“刷新预览”。' : '请先选择目标文件夹和导出内容。',
        style: TextStyle(fontSize: 12, color: context.neutral(0.48)),
      );
    }
    final summary = plan!.summary;
    final freeKnown = plan!.freeSpaceKnown;
    final insufficient = freeKnown && !plan!.sufficientSpace;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          sourceSummary,
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.48)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _StatChip(
              icon: Icons.music_note_rounded,
              label: '计划 ${summary.resolved} 首',
              tone: AppColors.accent,
            ),
            if (summary.duplicates > 0)
              _StatChip(
                icon: Icons.content_copy_rounded,
                label: '去重 ${summary.duplicates}',
                tone: context.neutral(0.5),
              ),
            if (summary.failed > 0)
              _StatChip(
                icon: Icons.error_outline_rounded,
                label: '失败 ${summary.failed}',
                tone: const Color(0xFFE0644F),
              ),
            _StatChip(
              icon: Icons.data_usage_rounded,
              label: '预计 ${formatBytes(plan!.estimatedBytes)}',
              tone: AppColors.accentAlt,
            ),
            if (freeKnown)
              _StatChip(
                icon: insufficient
                    ? Icons.sd_card_alert_rounded
                    : Icons.sd_card_rounded,
                label: '可用 ${formatBytes(plan!.freeSpaceBytes)}',
                tone: insufficient
                    ? const Color(0xFFE0644F)
                    : const Color(0xFF54D68C),
              ),
          ],
        ),
        if (insufficient) ...[
          const SizedBox(height: 10),
          const _WarningBanner(message: '目标空间不足：可更换目标文件夹、清理空间，或选择更小的导出预设。'),
        ],
        if (plan!.warnings.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final warning in plan!.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 15,
                    color: context.neutral(0.45),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      warning,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: context.neutral(0.56),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (plan!.items.isNotEmpty) ...[
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const ClampingScrollPhysics(),
              itemCount: plan!.items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) =>
                  _ExportItemRow(item: plan!.items[index]),
            ),
          ),
        ],
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.icon,
    required this.label,
    required this.tone,
  });

  final IconData icon;
  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: tone),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: tone,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportItemRow extends StatelessWidget {
  const _ExportItemRow({required this.item});

  final ExportItem item;

  @override
  Widget build(BuildContext context) {
    final title = item.song != null
        ? '${item.song!.displayName} · ${item.song!.displayArtist}'
        : (item.ref.isNotEmpty ? item.ref : item.input);
    final failed = item.status == 'failed';
    final done = item.status == 'done';
    final canceled = item.status == 'canceled';
    final skipped = item.status == 'skipped';
    final tone = failed
        ? const Color(0xFFE0644F)
        : canceled
        ? context.neutral(0.4)
        : done
        ? const Color(0xFF54D68C)
        : skipped
        ? context.neutral(0.4)
        : AppColors.accent;
    final subtitle = <String>[
      if (item.outputRel.isNotEmpty) item.outputRel,
      if (item.decision.isNotEmpty) _decisionLabel(item.decision),
      if (item.outputBytes > 0)
        '${formatBytes(item.outputBytes)}'
      else if (item.estimatedBytes > 0)
        '≈${formatBytes(item.estimatedBytes)}',
      if (item.lyricsRel.isNotEmpty) '+ ${item.lyricsRel}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: item.active
                  ? Padding(
                      padding: const EdgeInsets.all(4),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: item.progress <= 0
                            ? null
                            : item.progress.clamp(0, 1),
                        color: AppColors.accent,
                      ),
                    )
                  : Icon(
                      failed
                          ? Icons.error_rounded
                          : canceled
                          ? Icons.cancel_rounded
                          : done
                          ? Icons.check_circle_rounded
                          : skipped
                          ? Icons.remove_circle_outline_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 18,
                      color: tone,
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.index > 0 ? '${item.index.toString().padLeft(2, '0')} · ' : ''}$title',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.35,
                        color: context.neutral(0.48),
                      ),
                    ),
                  ],
                  if (failed || canceled) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (item.error.isNotEmpty) item.error,
                        if (item.hint.isNotEmpty) item.hint,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.35,
                        color: failed
                            ? const Color(0xFFE0644F)
                            : context.neutral(0.45),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _statusLabel(item.status),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: tone,
                ),
              ),
            ),
          ],
        ),
        if (item.status == 'downloading' || item.status == 'transcoding')
          Padding(
            padding: const EdgeInsets.only(left: 34, top: 4, right: 4),
            child: LinearProgressIndicator(
              minHeight: 2,
              value: item.progress <= 0 ? null : item.progress.clamp(0, 1),
            ),
          ),
      ],
    );
  }
}

String _statusLabel(String status) => switch (status) {
  'planned' => '计划',
  'pending' => '待处理',
  'resolving' => '解析中',
  'downloading' => '下载中',
  'transcoding' => '转码中',
  'writing' => '写入中',
  'done' => '完成',
  'skipped' => '跳过',
  'failed' => '失败',
  'canceled' => '已取消',
  _ => status,
};

String _decisionLabel(String decision) => switch (decision) {
  'passthrough' => '直接复制',
  'retag' => '重写标签',
  'transcode' => '转码',
  'pending' => '待下载',
  _ => decision,
};

String _jobStatusLabel(ExportJob job) => switch (job.status) {
  'planned' => '计划预览',
  'queued' => '排队中',
  'running' => '导出中',
  'done' => '导出完成',
  'partial' => '部分完成',
  'failed' => '导出失败',
  'canceled' => '已取消',
  _ => job.status,
};

class _ActiveJobView extends StatelessWidget {
  const _ActiveJobView({
    required this.job,
    required this.runError,
    required this.onCancel,
    required this.onRetry,
    required this.onOpenFolder,
    required this.onNewExport,
  });

  final ExportJob job;
  final String? runError;
  final ValueChanged<ExportJob> onCancel;
  final ValueChanged<ExportJob> onRetry;
  final VoidCallback? onOpenFolder;
  final VoidCallback onNewExport;

  @override
  Widget build(BuildContext context) {
    final statusTone = switch (job.status) {
      'done' => const Color(0xFF54D68C),
      'partial' => const Color(0xFFFFB020),
      'failed' => const Color(0xFFE0644F),
      'canceled' => context.neutral(0.45),
      _ => AppColors.accent,
    };
    final summary = job.summary;
    final canRetry =
        !job.isActive &&
        job.status != 'done' &&
        job.items.any(
          (item) =>
              (item.status == 'failed' || item.status == 'canceled') &&
              item.song != null &&
              item.index > 0,
        );
    final failedCount = summary.failed + summary.canceled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: statusTone.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      job.isActive
                          ? Icons.drive_folder_upload_rounded
                          : job.status == 'done'
                          ? Icons.check_rounded
                          : Icons.warning_amber_rounded,
                      size: 19,
                      color: statusTone,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _jobStatusLabel(job),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${job.options.presetName} · ${job.destination}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.neutral(0.48),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (job.isActive)
                    TextButton.icon(
                      onPressed: () => onCancel(job),
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
                      label: const Text('取消', style: TextStyle(fontSize: 12)),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFE0644F),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  minHeight: 7,
                  value: job.progress <= 0 && job.isActive
                      ? null
                      : job.progress.clamp(0, 1),
                  color: statusTone,
                  backgroundColor: context.neutral(0.08),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _StatChip(
                    icon: Icons.check_circle_outline_rounded,
                    label: '完成 ${summary.done}',
                    tone: const Color(0xFF54D68C),
                  ),
                  if (summary.active > 0)
                    _StatChip(
                      icon: Icons.sync_rounded,
                      label: '进行中 ${summary.active}',
                      tone: AppColors.accent,
                    ),
                  if (summary.skipped > 0)
                    _StatChip(
                      icon: Icons.content_copy_rounded,
                      label: '跳过 ${summary.skipped}',
                      tone: context.neutral(0.5),
                    ),
                  if (failedCount > 0)
                    _StatChip(
                      icon: Icons.error_outline_rounded,
                      label:
                          '失败 ${summary.failed}${summary.canceled > 0 ? ' · 取消 ${summary.canceled}' : ''}',
                      tone: const Color(0xFFE0644F),
                    ),
                  _StatChip(
                    icon: Icons.data_usage_rounded,
                    label: '预计 ${formatBytes(job.estimatedBytes)}',
                    tone: AppColors.accentAlt,
                  ),
                  if (job.actualBytes > 0)
                    _StatChip(
                      icon: Icons.sd_storage_rounded,
                      label: '实际 ${formatBytes(job.actualBytes)}',
                      tone: const Color(0xFF54D68C),
                    ),
                ],
              ),
              if (job.error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  job.error,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFE0644F),
                  ),
                ),
              ],
              if (runError != null) ...[
                const SizedBox(height: 10),
                Text(
                  runError!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFE0644F),
                  ),
                ),
              ],
              if (job.isTerminal) ...[
                const SizedBox(height: 10),
                if (job.playlistPath.isNotEmpty || job.manifestPath.isNotEmpty)
                  Text(
                    [
                      if (job.playlistRel.isNotEmpty) job.playlistRel,
                      if (job.manifestRel.isNotEmpty) job.manifestRel,
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.48),
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (onOpenFolder != null)
                      FilledButton.tonalIcon(
                        onPressed: onOpenFolder,
                        icon: const Icon(Icons.folder_open_rounded, size: 17),
                        label: const Text('打开文件夹'),
                      ),
                    if (canRetry)
                      OutlinedButton.icon(
                        onPressed: () => onRetry(job),
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const Text('重试失败项'),
                      ),
                    OutlinedButton.icon(
                      onPressed: onNewExport,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('再导出一份'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '导出明细 (${job.items.length})',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < job.items.length; i++) ...[
                if (i > 0) const Divider(height: 14),
                _ExportItemRow(item: job.items[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
