import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'loudness_chip.dart';
import 'shell_panel.dart';
import 'shell_top_bar.dart' show kShellTopBarHeight;
import 'song_tile.dart';

/// Right-hand play queue docked next to the content area on wide screens.
///
/// Mirrors MusicPlayer2's playlist panel: a header with queue stats and
/// actions, a search field, and rows that can be dragged, played or removed
/// without leaving the current page.
///
/// Layout follows the shell's 340px dock: 44px header, one stats line, a 32px
/// search field, 48px rows, and a one-line drag hint at the bottom. Everything
/// is hairline-separated rather than boxed, so the panel reads as a column of
/// the page and not as a second window.
class PlayQueuePanel extends StatefulWidget {
  const PlayQueuePanel({super.key, required this.onClose, this.width = 340});

  final VoidCallback onClose;
  final double width;

  @override
  State<PlayQueuePanel> createState() => _PlayQueuePanelState();
}

class _PlayQueuePanelState extends State<PlayQueuePanel> {
  static const double _rowExtent = 48;

  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealCurrent());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the now-playing row into view when the panel first opens, even if
  /// the queue is much longer than the panel.
  void _revealCurrent() {
    if (_revealed || !mounted) return;
    final player = context.read<PlayerController>();
    if (!_scroll.hasClients || player.index < 0) return;
    _revealed = true;
    final position = _scroll.position;
    final target =
        (player.index * _rowExtent - position.viewportDimension * 0.3).clamp(
          0.0,
          position.maxScrollExtent,
        );
    _scroll.jumpTo(target);
  }

  String _fmtLong(Duration duration) {
    if (duration.inHours > 0) {
      final minutes = duration.inMinutes % 60;
      return '${duration.inHours} 小时${minutes == 0 ? '' : ' $minutes 分'}';
    }
    return '${duration.inMinutes} 分钟';
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final app = context.watch<AppState>();
    final queue = player.queue;
    if (!_revealed && player.index >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealCurrent());
    }
    final query = _search.text.trim().toLowerCase();
    final entries = <MapEntry<int, Song>>[
      for (var index = 0; index < queue.length; index++)
        if (query.isEmpty ||
            queue[index].name.toLowerCase().contains(query) ||
            queue[index].artist.toLowerCase().contains(query))
          MapEntry(index, queue[index]),
    ];
    final total = queue.fold<Duration>(
      Duration.zero,
      (sum, song) => sum + Duration(seconds: song.duration),
    );

    return SizedBox(
      width: widget.width,
      child: ShellPanel(
        child: Column(
          children: [
            Container(
              height: kShellTopBarHeight,
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: context.subtleBorder.withValues(alpha: 0.65),
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
                child: Row(
                  children: [
                    const Text(
                      '播放队列',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.1,
                      ),
                    ),
                    if (queue.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Text(
                          '${queue.length}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    _PanelIconButton(
                      icon: Icons.playlist_add_rounded,
                      tooltip: '保存为歌单',
                      onPressed: queue.isEmpty
                          ? null
                          : () => showAddToCollectionSongs(
                              context,
                              List<Song>.of(queue),
                            ),
                    ),
                    _PanelIconButton(
                      icon: Icons.playlist_remove_rounded,
                      tooltip: '清空队列',
                      onPressed: queue.isEmpty
                          ? null
                          : () => _confirmClear(context, player),
                    ),
                    _PanelIconButton(
                      icon: Icons.last_page_rounded,
                      tooltip: '收起播放队列 (Ctrl+P)',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      queue.isEmpty
                          ? '暂无歌曲'
                          : '${queue.length} 首'
                                '${total <= Duration.zero ? '' : ' · ${_fmtLong(total)}'}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.42),
                      ),
                    ),
                  ),
                  LoudnessChip(
                    mode: app.settings.loudnessMode,
                    gainDb: player.loudnessGainDb,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: SizedBox(
                height: 34,
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: '在队列中搜索',
                    hintStyle: TextStyle(
                      fontSize: 12.5,
                      color: context.neutral(0.35),
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: context.subtleFill,
                    contentPadding: EdgeInsets.zero,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 17,
                      color: context.neutral(0.4),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除',
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: context.neutral(0.4),
                            ),
                          ),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide(color: context.subtleBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide(
                        color: AppColors.accent.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: queue.isEmpty
                  ? const EmptyState(
                      icon: Icons.queue_music_rounded,
                      title: '播放队列是空的',
                      subtitle: '播放歌曲后会出现在这里，\n之后可以拖动调整顺序。',
                    )
                  : entries.isEmpty
                  ? Center(
                      child: Text(
                        '没有匹配的歌曲',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.neutral(0.42),
                        ),
                      ),
                    )
                  : query.isEmpty
                  ? _reorderableList(context, player, app, entries)
                  : _plainList(context, player, app, entries),
            ),
            if (queue.length > 1 && query.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.drag_indicator_rounded,
                      size: 14,
                      color: context.neutral(0.3),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '拖动可调整播放顺序',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: context.neutral(0.3),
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

  Widget _reorderableList(
    BuildContext context,
    PlayerController player,
    AppState app,
    List<MapEntry<int, Song>> entries,
  ) {
    return ReorderableListView.builder(
      scrollController: _scroll,
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(left: 6, right: 6, bottom: 8),
      itemCount: entries.length,
      onReorderItem: (oldIndex, newIndex) {
        player.moveQueueItem(oldIndex, newIndex);
      },
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _QueueRow(
          key: ValueKey('queue-${entry.key}'),
          index: entry.key,
          song: entry.value,
          active: entry.key == player.index,
          coverUrl: app.api.coverUrl(
            entry.value.cover,
            source: entry.value.source,
          ),
          onPlay: () => unawaited(player.jumpTo(entry.key)),
          onRemove: () => player.removeFromQueue(entry.key),
          dragIndex: index,
        );
      },
    );
  }

  Widget _plainList(
    BuildContext context,
    PlayerController player,
    AppState app,
    List<MapEntry<int, Song>> entries,
  ) {
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.only(left: 6, right: 6, bottom: 8),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _QueueRow(
          key: ValueKey('filtered-${entry.key}'),
          index: entry.key,
          song: entry.value,
          active: entry.key == player.index,
          coverUrl: app.api.coverUrl(
            entry.value.cover,
            source: entry.value.source,
          ),
          onPlay: () => unawaited(player.jumpTo(entry.key)),
          onRemove: () => player.removeFromQueue(entry.key),
        );
      },
    );
  }

  Future<void> _confirmClear(
    BuildContext context,
    PlayerController player,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空播放队列'),
        content: const Text('只保留正在播放的歌曲，其余歌曲将从队列中移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    player.clearQueue();
    if (!context.mounted) return;
    showAppSnack(context, '已清空播放队列');
  }
}

class _PanelIconButton extends StatelessWidget {
  const _PanelIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      iconSize: 18,
      style: IconButton.styleFrom(
        foregroundColor: context.neutral(0.55),
        hoverColor: AppColors.accent.withValues(alpha: 0.08),
      ),
      icon: Icon(icon),
    );
  }
}

class _QueueRow extends StatefulWidget {
  const _QueueRow({
    super.key,
    required this.index,
    required this.song,
    required this.active,
    required this.coverUrl,
    required this.onPlay,
    required this.onRemove,
    this.dragIndex,
  });

  final int index;
  final Song song;
  final bool active;
  final String coverUrl;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  /// Position in the (possibly filtered) list; null disables dragging.
  final int? dragIndex;

  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: active
              ? AppColors.accent.withValues(alpha: 0.12)
              : _hover
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.05)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(AppRadius.md),
            hoverColor: Theme.of(context).colorScheme.primary
                .withValues(alpha: 0.05),
            onTap: widget.onPlay,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  // A slim accent bar is the cheapest "this is playing" cue and
                  // survives the row tint disappearing under the cursor.
                  Container(
                    width: 3,
                    height: 20,
                    margin: const EdgeInsets.only(left: 5, right: 4),
                    decoration: BoxDecoration(
                      color: active ? AppColors.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                  SizedBox(
                    width: 18,
                    child: Text(
                      '${widget.index + 1}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: active ? AppColors.accent : context.neutral(0.3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  CoverArt(
                    url: widget.coverUrl,
                    size: 34,
                    radius: 9,
                    seed: widget.song.displayName,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.song.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: active ? AppColors.accent : null,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          widget.song.displayArtist.isEmpty
                              ? widget.song.source
                              : widget.song.displayArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: context.neutral(0.42),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.song.duration > 0 ? widget.song.durationText : '',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: context.neutral(0.32),
                    ),
                  ),
                  SizedBox(
                    width: 24,
                    child: _hover
                        ? IconButton(
                            tooltip: '从队列移除',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 22,
                              height: 22,
                            ),
                            iconSize: 14,
                            onPressed: widget.onRemove,
                            icon: Icon(
                              Icons.close_rounded,
                              color: context.neutral(0.4),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(
                    width: 20,
                    child: widget.dragIndex == null
                        ? null
                        : ReorderableDragStartListener(
                            index: widget.dragIndex!,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: 16,
                                color: context.neutral(_hover ? 0.4 : 0.14),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 2),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
