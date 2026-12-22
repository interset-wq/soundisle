import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../../core/platform_tools.dart';
import '../../../core/tool_models.dart';
import '../../theme.dart';

const kToolAudioExts = [
  'mp3',
  'm4a',
  'aac',
  'flac',
  'wav',
  'ogg',
  'opus',
  'wma',
  'ape',
];
const kToolVideoExts = ['mp4', 'mkv', 'mov', 'flv', 'webm', 'ts'];

/// Formats the repair tool may also rename: the audio set plus the sidecars it
/// touches are handled by the core, so the picker only offers audio.
const kToolRepairExts = kToolAudioExts;

/// Result of classifying files dropped onto the toolbox window.
///
/// [tab] is the destination tab (-1 when nothing usable was dropped). Audio
/// follows the current tab when it is repair or trim, otherwise conversion;
/// a video-only drop opens the extractor with the first video.
class ToolDropPlan {
  const ToolDropPlan({
    required this.tab,
    required this.paths,
    this.unsupported = 0,
    this.ignoredVideos = 0,
    this.extraVideos = 0,
  });

  final int tab;
  final List<String> paths;
  final int unsupported;
  final int ignoredVideos;
  final int extraVideos;

  bool get isEmpty => paths.isEmpty;
}

ToolDropPlan planToolDrop(Iterable<String> files, int currentTab) {
  final audio = <String>[];
  final video = <String>[];
  final seenAudio = <String>{};
  final seenVideo = <String>{};
  var unsupported = 0;
  for (final raw in files) {
    final path = raw.trim();
    if (path.isEmpty) continue;
    final ext = fileExtOf(path);
    if (kToolAudioExts.contains(ext)) {
      if (seenAudio.add(path)) audio.add(path);
    } else if (kToolVideoExts.contains(ext)) {
      if (seenVideo.add(path)) video.add(path);
    } else {
      unsupported++;
    }
  }
  if (audio.isNotEmpty) {
    final tab = switch (currentTab) {
      1 => 1,
      2 => 2,
      _ => 0,
    };
    return ToolDropPlan(
      tab: tab,
      paths: audio,
      unsupported: unsupported,
      ignoredVideos: video.length,
    );
  }
  if (video.isNotEmpty) {
    return ToolDropPlan(
      tab: 3,
      paths: [video.first],
      unsupported: unsupported,
      extraVideos: video.length - 1,
    );
  }
  return ToolDropPlan(tab: -1, paths: const [], unsupported: unsupported);
}

String toolKindLabel(String kind) => switch (kind) {
  'convert' => '格式转换',
  'trim' => '剪辑',
  'extract' => '视频转音频',
  _ => kind,
};

String toolStatusLabel(ToolJob job) => switch (job.status) {
  toolStatusQueued => '排队中',
  toolStatusRunning => '处理中',
  toolStatusDone => '已完成',
  toolStatusFailed => '失败',
  toolStatusCanceled => '已取消',
  _ => job.status,
};

String toolErrorKindLabel(String kind) => switch (kind) {
  'corrupt' => '输入文件损坏或无法解析',
  'unsupported' => '不支持的格式或编码',
  'missing_ffmpeg' => '未找到可用的编码器',
  'timeout' => '处理超时',
  'interrupted' => '应用退出时中断',
  'canceled' => '已取消',
  'io' => '读写失败',
  _ => '处理失败',
};

/// `mm:ss.mmm` for display and for the typed range fields.
String formatClock(int ms) {
  if (ms < 0) ms = 0;
  final minutes = ms ~/ 60000;
  final seconds = (ms % 60000) ~/ 1000;
  final millis = ms % 1000;
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${millis.toString().padLeft(3, '0')}';
}

/// Parses `mm:ss.mmm`, `m:ss`, or plain seconds such as `12.5`. Returns null
/// when the text is not a usable time.
int? parseClock(String text) {
  final value = text.trim();
  if (value.isEmpty) return null;
  final parts = value.split(':');
  if (parts.length > 2) return null;
  final seconds = double.tryParse(parts.last);
  if (seconds == null || seconds < 0) return null;
  var total = seconds * 1000;
  if (parts.length == 2) {
    final minutes = int.tryParse(parts.first);
    if (minutes == null || minutes < 0) return null;
    total += minutes * 60000;
  }
  return total.round();
}

String formatDurationSeconds(int ms) {
  final totalSeconds = (ms / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

/// Rounded surface used by every toolbox section.
class ToolPanel extends StatelessWidget {
  const ToolPanel({super.key, this.title, this.trailing, required this.child});

  final String? title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    title!,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
          ],
          child,
        ],
      ),
    );
  }
}

enum ToolNoticeTone { info, warning, error }

/// Inline banner for capability gaps, validation results and failures.
class ToolNotice extends StatelessWidget {
  const ToolNotice({
    super.key,
    required this.message,
    this.tone = ToolNoticeTone.info,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final ToolNoticeTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      ToolNoticeTone.info => AppColors.accent,
      ToolNoticeTone.warning => const Color(0xFFD08A2E),
      ToolNoticeTone.error => const Color(0xFFE0644F),
    };
    final icon = switch (tone) {
      ToolNoticeTone.info => Icons.info_outline_rounded,
      ToolNoticeTone.warning => Icons.warning_amber_rounded,
      ToolNoticeTone.error => Icons.error_outline_rounded,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: SelectableText(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: context.neutral(0.8),
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(actionLabel!, style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

/// Shown when a list has nothing to display yet.
class ToolEmptyState extends StatelessWidget {
  const ToolEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: context.neutral(0.28)),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: context.neutral(0.7),
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: context.neutral(0.45),
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 14), action!],
          ],
        ),
      ),
    );
  }
}

/// A selectable chip that can be disabled with a reason in its tooltip.
class ToolChoice extends StatelessWidget {
  const ToolChoice({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.disabledReason,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final accent = AppColors.accent;
    final chip = ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: !enabled
              ? context.neutral(0.3)
              : selected
              ? accent
              : context.neutral(0.6),
        ),
      ),
      selected: selected,
      onSelected: enabled ? (_) => onTap!() : null,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(
        color: selected ? accent.withValues(alpha: 0.32) : Colors.transparent,
      ),
      selectedColor: accent.withValues(alpha: 0.1),
      backgroundColor: context.neutral(0.04),
    );
    if (!enabled && disabledReason != null) {
      return Tooltip(message: disabledReason!, child: chip);
    }
    return chip;
  }
}

/// Field label above a control, used consistently across tool forms.
class ToolField extends StatelessWidget {
  const ToolField({
    super.key,
    required this.label,
    required this.child,
    this.hint,
  });

  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.5)),
        ),
        const SizedBox(height: 6),
        child,
        if (hint != null) ...[
          const SizedBox(height: 5),
          Text(
            hint!,
            style: TextStyle(fontSize: 11, color: context.neutral(0.38)),
          ),
        ],
      ],
    );
  }
}

/// Output folder row. Picks through the native dialog when available and
/// otherwise accepts a typed path.
class ToolOutputDirField extends StatelessWidget {
  const ToolOutputDirField({
    super.key,
    required this.path,
    required this.fallback,
    required this.onChanged,
  });

  final String path;
  final String fallback;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final shown = path.isEmpty ? fallback : path;
    return ToolField(
      label: '输出目录',
      hint: path.isEmpty
          ? '未指定时使用默认目录；同名文件会自动编号，不会覆盖。'
          : '同名文件会自动编号（name (1).ext），不会覆盖已有文件。',
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 34,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Text(
                shown,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.neutral(0.7)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: () async {
              final picked = await pickToolDirectory(shown);
              if (picked != null && picked.isNotEmpty) onChanged(picked);
            },
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 34),
            ),
            child: const Text('更改', style: TextStyle(fontSize: 12)),
          ),
          if (path.isNotEmpty)
            IconButton(
              tooltip: '恢复默认目录',
              onPressed: () => onChanged(''),
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.restart_alt_rounded,
                size: 18,
                color: context.neutral(0.5),
              ),
            ),
        ],
      ),
    );
  }
}

Future<List<String>> pickToolFiles({
  required List<String> extensions,
  required String label,
}) async {
  final files = await openFiles(
    acceptedTypeGroups: [XTypeGroup(label: label, extensions: extensions)],
  );
  final paths = <String>[];
  for (final file in files) {
    paths.add(await stagePickedPath(file.path));
  }
  return paths;
}

Future<String?> pickToolFile({
  required List<String> extensions,
  required String label,
}) async {
  final file = await openFile(
    acceptedTypeGroups: [XTypeGroup(label: label, extensions: extensions)],
  );
  final path = file?.path;
  if (path == null) return null;
  return stagePickedPath(path);
}

Future<String?> pickToolDirectory(String initial) {
  return getDirectoryPath(
    initialDirectory: initial.isEmpty ? null : initial,
    confirmButtonText: '选择此文件夹',
  );
}

String baseName(String path) {
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

String baseStem(String path) {
  final name = baseName(path);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

String fileExtOf(String path) {
  final name = baseName(path);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}
