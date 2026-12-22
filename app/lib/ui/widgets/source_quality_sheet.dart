import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import 'download_quality_sheet.dart';
import 'common.dart';
import 'song_table.dart' show formatBytes;

/// 「音源与音质」面板，从播放页顶部的音源胶囊打开。
///
/// myMusic 把换源和音质做成了播放页上的第一等公民：听到一首歌发现这个源只有
/// 试听或者音质不行，就地换一个源，不用回搜索结果里挑。这里沿用同样的思路：
/// 换源保留队列顺序和播放进度，音质则决定之后下载的下限。
Future<void> showSourceQualitySheet(BuildContext context, Song song) {
  final wide = MediaQuery.sizeOf(context).width >= 700;
  final panel = _SourceQualityPanel(song: song);
  if (!wide) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => panel,
    );
  }
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Theme.of(dialogContext).colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: panel,
      ),
    ),
  );
}

class _SourceQualityPanel extends StatefulWidget {
  const _SourceQualityPanel({required this.song});

  final Song song;

  @override
  State<_SourceQualityPanel> createState() => _SourceQualityPanelState();
}

class _SourceQualityPanelState extends State<_SourceQualityPanel> {
  String? _switching;
  String? _qualitySource;
  Future<List<SourceQualityReport>>? _qualityFuture;

  Song get song => widget.song;

  Future<void> _switchTo(
    AppState app,
    PlayerController player,
    String id,
  ) async {
    if (id == song.source) return;
    setState(() => _switching = id);
    final sourceName = app.sourceName(id);
    try {
      final response = await app.api.search(
        query: '${song.displayName} ${song.displayArtist}'.trim(),
        type: 'song',
        sources: [id],
        limit: 12,
      );
      final candidates = response.groups.expand((g) => g.songs).toList();
      final match = _bestMatch(candidates, song);
      if (!mounted) return;
      if (match == null) {
        showAppSnack(context, '$sourceName 里没找到这首歌');
        return;
      }
      await player.switchSource(match);
      if (!mounted) return;
      final bits = [
        if (match.ext.isNotEmpty) match.ext.toUpperCase(),
        if (match.bitrate > 0) '${match.bitrate} kbps',
      ];
      showAppSnack(
        context,
        '已切换到 $sourceName${bits.isEmpty ? '' : ' · ${bits.join(' ')}'}',
      );
      Navigator.pop(context);
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  /// Picks the copy that is most likely the same recording: exact title match
  /// first, then artist overlap, then the closest duration within 8s. Anything
  /// else is rejected rather than quietly playing a cover or a live version.
  Song? _bestMatch(List<Song> candidates, Song origin) {
    final title = _normalize(origin.name);
    final artist = _normalize(origin.artist.split(RegExp(r'[/,、&]')).first);
    Song? best;
    var bestScore = 0.0;
    for (final c in candidates) {
      final cTitle = _normalize(c.name);
      var score = 0.0;
      if (cTitle == title) {
        score += 6;
      } else if (cTitle.contains(title) || title.contains(cTitle)) {
        score += 2;
      } else {
        continue;
      }
      final cArtist = _normalize(c.artist);
      if (cArtist.isNotEmpty && artist.isNotEmpty && cArtist.contains(artist)) {
        score += 3;
      }
      if (origin.duration > 0 && c.duration > 0) {
        final diff = (origin.duration - c.duration).abs();
        if (diff <= 3) {
          score += 4;
        } else if (diff <= 8) {
          score += 1;
        } else if (diff > 30) {
          score -= 3;
        }
      }
      if (c.isVip) score -= 0.5;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    return bestScore >= 6 ? best : null;
  }

  String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r'[\(（\[【].*?[\)）\]】]'), '');

  Future<List<SourceQualityReport>> _qualityFor(
    AppState app,
    String source, {
    bool refresh = false,
  }) {
    if (refresh || _qualityFuture == null || _qualitySource != source) {
      _qualitySource = source;
      _qualityFuture = app.api.fetchQualities(
        sources: [source],
        refresh: refresh,
      );
    }
    return _qualityFuture!;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final live = player.current ?? song;
    final sources = app.enabledSourcesSupporting('search_song');
    final sourceInfo = app.sourceInfo(live.source);
    final preview = live.isPreview || live.extra['preview'] == 'true';
    final sourceNote = [
      if (sourceInfo?.previewOnly == true) '该音源仅提供试听片段，完整播放或下载需订阅/凭据',
      if (sourceInfo?.credentialHint.isNotEmpty == true)
        sourceInfo!.credentialHint,
      if (sourceInfo?.caveats.isNotEmpty == true) ...sourceInfo!.caveats,
    ].where((e) => e.trim().isNotEmpty).toSet().join('；');
    final canSwitch =
        sources.length > 1 ||
        (sources.isNotEmpty && !sources.any((s) => s.id == live.source));
    final meta = [
      if (live.ext.isNotEmpty) live.ext.toUpperCase(),
      if (live.bitrate > 0) '${live.bitrate} kbps',
      if (live.size > 0) formatBytes(live.size),
      if (live.duration > 0) _duration(live.duration),
    ];
    final actualFormat = live.ext.isEmpty ? '未知' : live.ext.toUpperCase();

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Text(
                  '音源与音质',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    meta.isEmpty ? '' : meta.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.neutral(0.4),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '当前播放来源 ${app.sourceName(live.source)}',
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
            ),
            const SizedBox(height: 14),
            _label(context, '当前实际音质'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InfoPill(
                  icon: Icons.audio_file_rounded,
                  label: actualFormat,
                  tone: preview ? const Color(0xFFFFC857) : null,
                ),
                if (live.bitrate > 0)
                  _InfoPill(
                    icon: Icons.speed_rounded,
                    label: '${live.bitrate} kbps',
                  ),
                if (live.size > 0)
                  _InfoPill(
                    icon: Icons.sd_storage_outlined,
                    label: formatBytes(live.size),
                  ),
                if (live.isVip)
                  const _InfoPill(
                    icon: Icons.workspace_premium_outlined,
                    label: 'VIP',
                    tone: Color(0xFFFFC857),
                  ),
              ],
            ),
            if (preview) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC857).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFFFFC857).withValues(alpha: 0.35),
                  ),
                ),
                child: const Text(
                  '当前是试听片段：下载会拒绝 preview 结果，请切换到完整音源。',
                  style: TextStyle(fontSize: 11, height: 1.4),
                ),
              ),
            ],
            if (sourceNote.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: context.subtleFill,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: context.subtleBorder),
                ),
                child: Text(
                  sourceNote,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: context.neutral(0.58),
                  ),
                ),
              ),
            ],
            if (canSwitch) ...[
              const SizedBox(height: 18),
              _label(context, '切换音源'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final source in sources)
                    _Chip(
                      label: source.name,
                      selected: source.id == live.source,
                      busy: _switching == source.id,
                      onTap: _switching != null
                          ? null
                          : () => _switchTo(app, player, source.id),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '同名歌曲在不同音源可能是不同版本、码率和格式，切换后实际音质以播放结果为准。',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: context.neutral(0.32),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: _label(context, '该音源可用音质')),
                IconButton(
                  tooltip: '刷新音质探测',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  onPressed: () {
                    setState(() {
                      _qualityFuture = _qualityFor(
                        app,
                        live.source,
                        refresh: true,
                      );
                    });
                  },
                ),
              ],
            ),
            FutureBuilder<List<SourceQualityReport>>(
              future: _qualityFor(app, live.source),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '正在探测当前账号可用的音质档位…',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.46),
                        ),
                      ),
                    ],
                  );
                }
                if (snapshot.hasError) {
                  return Text(
                    '无法读取音质信息：${snapshot.error}',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: context.neutral(0.46),
                    ),
                  );
                }
                final reports = snapshot.data ?? const <SourceQualityReport>[];
                if (reports.isEmpty) {
                  return Text(
                    '该音源暂无音质信息。',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.neutral(0.46),
                    ),
                  );
                }
                final report = reports.first;
                return _QualityReportBlock(report: report);
              },
            ),
            const SizedBox(height: 18),
            _label(context, '播放音质偏好'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in kQualityProfileIds)
                  _Chip(
                    label: qualityProfileLabel(id),
                    selected: app.settings.playbackQuality == id,
                    onTap: () => app.setPlaybackQuality(id),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '播放音质：${qualityProfileSummary(app.settings.playbackQuality)}。'
              '播放与下载音质互相独立；下载音质在「设置 → 本地库与下载」中调整。',
              style: TextStyle(
                fontSize: 11,
                height: 1.45,
                color: context.neutral(0.32),
              ),
            ),
            const SizedBox(height: 14),
            _label(context, '下载音质偏好'),
            const SizedBox(height: 8),
            Text(
              '${qualityProfileLabel(app.settings.downloadProfile)} · '
              '${qualityProfileSummary(app.settings.downloadProfile)}'
              '${app.settings.preferredFormat.isEmpty ? ' · 任意格式' : ' · 目标格式 ${formatLabel(app.settings.preferredFormat)}'}',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: context.neutral(0.46),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      color: context.neutral(0.5),
    ),
  );

  String _duration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.icon, required this.label, this.tone});

  final IconData icon;
  final String label;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final color = tone ?? AppColors.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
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

class _QualityReportBlock extends StatelessWidget {
  const _QualityReportBlock({required this.report});

  final SourceQualityReport report;

  @override
  Widget build(BuildContext context) {
    final statusText = switch (report.status) {
      'available' =>
        report.vipGated
            ? '当前账号可用；标有 VIP 的档位属于会员权益，实际可下载档位以探测结果为准。'
            : '已按当前账号/登录状态探测到可用的档位与格式。',
      'preview_only' => '该音源仅提供试听片段，不会返回完整音频。',
      'login_required' => '需要登录 Cookie / 会员权益才能探测与选择音质档位。',
      'unsupported' => '该音源不暴露可选音质接口，使用音源默认音质。',
      _ => report.hint.isEmpty ? '暂无可用的完整音质档位。' : report.hint,
    };
    final warning = report.status != 'available';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: warning
                ? const Color(0xFFFFC857).withValues(alpha: 0.12)
                : context.subtleFill,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: warning
                  ? const Color(0xFFFFC857).withValues(alpha: 0.35)
                  : context.subtleBorder,
            ),
          ),
          child: Text(
            statusText,
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: warning ? null : context.neutral(0.55),
            ),
          ),
        ),
        if (report.tiers.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tier in report.tiers)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: context.subtleFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.subtleBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tier.label.isEmpty ? tier.value : tier.label,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (tier.vip) ...[
                            const SizedBox(width: 5),
                            const Icon(
                              Icons.workspace_premium_outlined,
                              size: 12,
                              color: Color(0xFFFFC857),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (tier.format.isNotEmpty) tier.format.toUpperCase(),
                          if (tier.bitrate > 0) '${tier.bitrate} kbps',
                          if (tier.vip) 'VIP',
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 10,
                          color: context.neutral(0.45),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final bool selected;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.14) : context.subtleFill,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.55)
                : context.subtleBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              ),
              const SizedBox(width: 6),
            ] else if (selected) ...[
              Icon(Icons.check_rounded, size: 13, color: accent),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? accent : context.neutral(0.75),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
