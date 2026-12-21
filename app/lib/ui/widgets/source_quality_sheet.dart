import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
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

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final live = player.current ?? song;
    final sources = app.enabledSources.where((s) => s.search).toList();
    final meta = [
      if (live.ext.isNotEmpty) live.ext.toUpperCase(),
      if (live.bitrate > 0) '${live.bitrate} kbps',
      if (live.size > 0) formatBytes(live.size),
      if (live.duration > 0) _duration(live.duration),
    ];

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
              '当前播放来自 ${app.sourceName(live.source)}',
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.4)),
            ),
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
              '换源会用「歌名 + 歌手」在该音源重新检索同一首歌，'
              '保留播放进度和队列顺序；找不到同名歌曲时不会乱播别的版本。',
              style: TextStyle(
                fontSize: 11,
                height: 1.45,
                color: context.neutral(0.32),
              ),
            ),
            const SizedBox(height: 20),
            _label(context, '音质偏好'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Chip(
                  label: '跟随音源',
                  selected: app.settings.preferredQuality == 'best',
                  onTap: () => app.setPreferredQuality('best'),
                ),
                _Chip(
                  label: '高品质 320k',
                  selected: app.settings.preferredQuality == 'high',
                  onTap: () => app.setPreferredQuality('high'),
                ),
                _Chip(
                  label: '无损优先',
                  selected: app.settings.preferredQuality == 'lossless',
                  onTap: () => app.setPreferredQuality('lossless'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '播放取流由音源决定，这里约束的是下载：'
              '「高品质」要求 320 kbps 以上，「无损优先」优先拿 FLAC/WAV，'
              '音源没有无损时会退回最高可用档。',
              style: TextStyle(
                fontSize: 11,
                height: 1.45,
                color: context.neutral(0.32),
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
