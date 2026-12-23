import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'song_table.dart' show formatBytes;

/// Result of the per-song download version sheet.
///
/// A non-empty [tier] pins that exact source version for this download. When
/// [remember] is true the caller also stores it as the default download tier.
class DownloadVersionChoice {
  const DownloadVersionChoice({required this.tier, this.remember = false});

  final String tier;
  final bool remember;
}

/// Estimated file size for a duration and constant bitrate, or null when the
/// source does not publish either (lossless tiers often omit the bitrate).
int? estimateDownloadBytes(int durationSeconds, int bitrateKbps) {
  if (durationSeconds <= 0 || bitrateKbps <= 0) return null;
  return (durationSeconds * bitrateKbps * 1000 / 8).round();
}

bool _losslessTier(SourceQualityTier tier) => switch (tier.format) {
  'flac' || 'wav' || 'alac' || 'ape' || 'aiff' || 'dsf' || 'dff' => true,
  _ => false,
};

/// Opens the download version sheet for one online song.
///
/// The rows are the source's actual runtime tiers from `/api/v1/qualities`
/// (not a fixed generic list), so QQ can offer 640 kbps OGG while another
/// source offers MP3/FLAC tiers. When the source exposes no selectable tiers
/// the sheet falls back to the saved global download policy.
Future<DownloadVersionChoice?> showDownloadVersionSheet(
  BuildContext context, {
  required Song song,
  required AppState app,
}) {
  return showModalBottomSheet<DownloadVersionChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => DownloadVersionSheet(song: song, app: app),
  );
}

/// Shows the version picker, remembers the choice when requested, and queues
/// the download. Returns null when the user dismissed the sheet.
Future<DownloadEnqueueResult?> downloadSongWithVersionPicker(
  BuildContext context,
  AppState app,
  Song song,
) async {
  final choice = await showDownloadVersionSheet(context, song: song, app: app);
  if (choice == null) return null;
  if (choice.remember && choice.tier.isNotEmpty) {
    await app.setDownloadTier(choice.tier);
  }
  return choice.tier.isEmpty
      ? app.downloadSongs([song])
      : app.downloadSongs([song], tier: choice.tier);
}

class DownloadVersionSheet extends StatefulWidget {
  const DownloadVersionSheet({
    super.key,
    required this.song,
    required this.app,
  });

  final Song song;
  final AppState app;

  @override
  State<DownloadVersionSheet> createState() => _DownloadVersionSheetState();
}

class _DownloadVersionSheetState extends State<DownloadVersionSheet> {
  late Future<List<SourceQualityReport>> _future;
  String? _selected;
  bool _remember = false;

  @override
  void initState() {
    super.initState();
    _future = _load(refresh: false);
  }

  Future<List<SourceQualityReport>> _load({required bool refresh}) => widget
      .app
      .api
      .fetchQualities(sources: [widget.song.source], refresh: refresh);

  void _retry() {
    setState(() {
      _selected = null;
      _future = _load(refresh: true);
    });
  }

  String _initialTier(List<SourceQualityTier> tiers, AppSettings settings) {
    if (tiers.isEmpty) return '';
    if (settings.downloadTier.isNotEmpty) {
      for (final tier in tiers) {
        if (tier.value == settings.downloadTier) return tier.value;
      }
    }
    Iterable<SourceQualityTier> matches(
      bool Function(SourceQualityTier) test,
    ) => tiers.where(test);
    SourceQualityTier? pick(bool Function(SourceQualityTier) test) {
      for (final tier in matches(test)) {
        return tier;
      }
      return null;
    }

    final selected = switch (settings.downloadProfile) {
      'compact' =>
        pick((t) => t.value == 'low' || (t.bitrate > 0 && t.bitrate <= 96)) ??
            tiers.last,
      'standard' =>
        pick(
              (t) =>
                  t.value == 'standard' ||
                  t.value == 'higher' ||
                  (t.bitrate > 0 && t.bitrate >= 96 && t.bitrate <= 192),
            ) ??
            tiers.last,
      'high' =>
        pick(
              (t) =>
                  t.value == 'high' || (t.bitrate >= 256 && !_losslessTier(t)),
            ) ??
            tiers.first,
      'lossless' =>
        pick(
              (t) =>
                  _losslessTier(t) ||
                  t.value == 'lossless' ||
                  t.value == 'hires' ||
                  t.value == 'master',
            ) ??
            tiers.first,
      _ => tiers.first,
    };
    return selected.value;
  }

  String _policySummary(AppSettings settings) {
    final tier = settings.downloadTier;
    if (tier.isNotEmpty) {
      return '全局已记住 ${downloadTierLabel(tier)}';
    }
    final profile = qualityProfileLabel(settings.downloadProfile);
    final format = settings.preferredFormat.isEmpty
        ? '任意格式'
        : settings.preferredFormat.toUpperCase();
    return '全局偏好：$profile · $format';
  }

  String _tierLabel(SourceQualityTier tier) =>
      tier.label.isEmpty ? downloadTierLabel(tier.value) : tier.label;

  String _statusText(SourceQualityReport report, int count) {
    if (report.previewOnly) {
      return '该音源只提供试听片段，无法下载完整音频。请到播放页切换音源后再试。';
    }
    return switch (report.status) {
      'available' =>
        '已探测到 $count 个当前账号可用的版本，点选后再开始下载。'
            '${report.vipGated ? '带 VIP 标记的版本需要对应会员权益。' : ''}',
      'login_required' => '需要登录该平台账号才能查看完整版本；当前可先按全局偏好下载。',
      'unsupported' => '该音源不提供可选音质档位，将按全局偏好下载音源默认版本。',
      'unavailable' =>
        report.hint.isEmpty ? '暂时探测不到可用版本，可刷新重试，或按全局偏好下载。' : report.hint,
      _ =>
        report.error.isEmpty
            ? '暂时无法探测可用版本；可刷新重试，或按全局偏好下载。'
            : '音质探测失败：${report.error}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final song = widget.song;
    final accent = AppColors.accent;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: FutureBuilder<List<SourceQualityReport>>(
          future: _future,
          builder: (context, snapshot) {
            final reports = snapshot.data ?? const <SourceQualityReport>[];
            final report = reports.isEmpty ? null : reports.first;
            final tiers = report?.tiers ?? const <SourceQualityTier>[];
            final available = report?.available == true && tiers.isNotEmpty;
            if (available && _selected == null) {
              _selected = _initialTier(tiers, app.settings);
            }
            final loading = snapshot.connectionState == ConnectionState.waiting;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Icon(
                        Icons.download_for_offline_rounded,
                        size: 21,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '选择下载版本',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${song.displayName} · ${app.sourceName(song.source)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.neutral(0.48),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 19),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (loading)
                  _loadingState(context)
                else if (snapshot.hasError)
                  _messageCard(
                    context,
                    icon: Icons.cloud_off_rounded,
                    text: '无法探测可用版本：${snapshot.error}',
                    warning: true,
                  )
                else if (report == null)
                  _messageCard(
                    context,
                    icon: Icons.info_outline_rounded,
                    text: '没有拿到音源信息，将按全局偏好下载。',
                  )
                else
                  _messageCard(
                    context,
                    icon: available
                        ? Icons.verified_rounded
                        : report.previewOnly
                        ? Icons.workspace_premium_outlined
                        : Icons.info_outline_rounded,
                    text: _statusText(report, tiers.length),
                    warning: !available,
                  ),
                if (available) ...[
                  const SizedBox(height: 12),
                  for (var i = 0; i < tiers.length; i++)
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i == tiers.length - 1 ? 0 : 8,
                      ),
                      child: _TierRow(
                        tier: tiers[i],
                        label: _tierLabel(tiers[i]),
                        fallbackFormat: song.ext,
                        estimateBytes: estimateDownloadBytes(
                          song.duration,
                          tiers[i].bitrate,
                        ),
                        selected: _selected == tiers[i].value,
                        onTap: () => setState(() => _selected = tiers[i].value),
                      ),
                    ),
                  const SizedBox(height: 14),
                  _RememberToggle(
                    value: _remember,
                    onChanged: (value) => setState(() => _remember = value),
                    title: '以后都用这个版本',
                    subtitle: _remember
                        ? '将「${_tierLabel(tiers.firstWhere((t) => t.value == _selected, orElse: () => tiers.first))}」设为默认下载版本'
                        : '仅本次生效；可在 设置 → 下载音质 中修改全局偏好',
                  ),
                  const SizedBox(height: 14),
                ],
                if (!loading &&
                    !snapshot.hasError &&
                    report != null &&
                    !available &&
                    !report.previewOnly)
                  const SizedBox(height: 14),
                if (!loading)
                  _buttons(
                    context,
                    report: report,
                    available: available,
                    tiers: tiers,
                  ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    _policySummary(app.settings),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.neutral(0.38),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _loadingState(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 168,
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '正在探测可用音频版本…',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '只列出当前账号实际可用的档位、格式与码率',
            style: TextStyle(fontSize: 10.5, color: context.neutral(0.42)),
          ),
        ],
      ),
    );
  }

  Widget _messageCard(
    BuildContext context, {
    required IconData icon,
    required String text,
    bool warning = false,
  }) {
    final color = warning ? const Color(0xFFD49A2A) : AppColors.accent;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: warning ? 0.09 : 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: context.neutral(0.64),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buttons(
    BuildContext context, {
    required SourceQualityReport? report,
    required bool available,
    required List<SourceQualityTier> tiers,
  }) {
    if (available) {
      final selected = _selected;
      return SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: selected == null
              ? null
              : () => Navigator.pop(
                  context,
                  DownloadVersionChoice(tier: selected, remember: _remember),
                ),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('下载此版本'),
        ),
      );
    }
    final previewOnly = report?.previewOnly == true;
    if (previewOnly) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('知道了'),
        ),
      );
    }
    final error = report == null;
    return Row(
      children: [
        if (error || report.status != 'unsupported')
          TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('重新探测'),
          ),
        const Spacer(),
        FilledButton.icon(
          onPressed: () =>
              Navigator.pop(context, const DownloadVersionChoice(tier: '')),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('按全局偏好下载'),
        ),
      ],
    );
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow({
    required this.tier,
    required this.label,
    required this.fallbackFormat,
    required this.estimateBytes,
    required this.selected,
    required this.onTap,
  });

  final SourceQualityTier tier;
  final String label;
  final String fallbackFormat;
  final int? estimateBytes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final format = tier.format.isNotEmpty ? tier.format : fallbackFormat;
    final lossless = _losslessTier(tier);
    final meta = <String>[
      if (format.isNotEmpty) format.toUpperCase(),
      if (tier.bitrate > 0) '${tier.bitrate} kbps',
      if (estimateBytes != null) '约 ${formatBytes(estimateBytes!)}',
      if (lossless) '无损',
    ].join(' · ');
    return Material(
      color: selected ? accent.withValues(alpha: 0.10) : context.subtleFill,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.fast),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.55)
                  : context.subtleBorder,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              _FormatBadge(format: format, lossless: lossless),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? accent
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                        if (tier.vip) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD49A2A)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              'VIP',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB17A10),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta.isEmpty ? '实际格式与码率以下载结果为准' : meta,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.48),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 19,
                color: selected ? accent : context.neutral(0.34),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatBadge extends StatelessWidget {
  const _FormatBadge({required this.format, required this.lossless});

  final String format;
  final bool lossless;

  @override
  Widget build(BuildContext context) {
    final label = format.isEmpty ? 'AUDIO' : format.toUpperCase();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = lossless ? const Color(0xFFD49A2A) : AppColors.accent;
    return Container(
      width: 44,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: base.withValues(alpha: dark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: base.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontSize: label.length > 4 ? 8.5 : 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
          color: base,
        ),
      ),
    );
  }
}

class _RememberToggle extends StatelessWidget {
  const _RememberToggle({
    required this.value,
    required this.onChanged,
    required this.title,
    required this.subtitle,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: value ? accent.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: value
                ? accent.withValues(alpha: 0.35)
                : context.subtleBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              value
                  ? Icons.bookmark_added_rounded
                  : Icons.bookmark_add_outlined,
              size: 19,
              color: value ? accent : context.neutral(0.46),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.4,
                      color: context.neutral(0.44),
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }
}
