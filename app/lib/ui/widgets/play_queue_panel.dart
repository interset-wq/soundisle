import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'song_tile.dart';

/// Right-hand play queue docked next to the content area on wide screens.
///
/// Mirrors MusicPlayer2's playlist panel: a header with queue stats and
/// actions, a search field, and rows that can be dragged, played or removed
/// without leaving the current page.
class PlayQueuePanel extends StatefulWidget {
  const PlayQueuePanel({super.key, required this.onClose, this.width = 344});

  final VoidCallback onClose;
  final double width;

  @override
  State<PlayQueuePanel> createState() => _PlayQueuePanelState();
}

class _PlayQueuePanelState extends State<PlayQueuePanel> {
  static const double _rowExtent = 54;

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
    final target = (player.index * _rowExtent -
            position.viewportDimension * 0.3)
        .clamp(0.0, position.maxScrollExtent);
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

    return Container(
      width: widget.width,
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 6, 0),
            child: Row(
              children: [
                const Icon(
                  Icons.queue_music_rounded,
                  size: 18,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 8),
                const Text(
                  '播放队列',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 8),
                if (queue.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: context.neutral(0.07),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${queue.length}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: context.neutral(0.6),
                      ),
                    ),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: '保存为歌单',
                  visualDensity: VisualDensity.compact,
                  onPressed: queue.isEmpty
                      ? null
                      : () => showAddToCollectionSongs(
                          context,
                          List<Song>.of(queue),
                        ),
                  icon: const Icon(Icons.playlist_add_rounded, size: 19),
                ),
                IconButton(
                  tooltip: '清空队列',
                  visualDensity: VisualDensity.compact,
                  onPressed: queue.isEmpty
                      ? null
                      : () => _confirmClear(context, player),
                  icon: const Icon(Icons.playlist_remove_rounded, size: 19),
                ),
                IconButton(
                  tooltip: '收起播放队列 (Ctrl+P)',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                  icon: Icon(
                    Icons.last_page_rounded,
                    size: 18,
                    color: context.neutral(0.55),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                queue.isEmpty
                    ? '暂无歌曲'
                    : '${queue.length} 首'
                          '${total <= Duration.zero ? '' : ' · ${_fmtLong(total)}'}',
                style: TextStyle(fontSize: 11, color: context.neutral(0.42)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: SizedBox(
              height: 36,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: '在队列中搜索',
                  isDense: true,
                  filled: true,
                  fillColor: context.subtleFill,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: context.neutral(0.45),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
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
                            size: 15,
                            color: context.neutral(0.45),
                          ),
                        ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(
                      color: AppColors.accent.withValues(alpha: 0.5),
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
                        fontSize: 12.5,
                        color: context.neutral(0.45),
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
      padding: const EdgeInsets.only(bottom: 8),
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
      padding: const EdgeInsets.only(bottom: 8),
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color: active
              ? AppColors.accent.withValues(alpha: 0.10)
              : _hover
              ? context.neutral(0.04)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(10),
            onTap: widget.onPlay,
            child: SizedBox(
              height: 52,
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Center(
                      child: active
                          ? const Icon(
                              Icons.graphic_eq_rounded,
                              size: 18,
                              color: AppColors.accent,
                            )
                          : Text(
                              '${widget.index + 1}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.neutral(0.3),
                              ),
                            ),
                    ),
                  ),
                  CoverArt(
                    url: widget.coverUrl,
                    size: 34,
                    radius: 8,
                    seed: widget.song.name,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.song.name,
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
                        const SizedBox(height: 2),
                        Text(
                          widget.song.artist.isEmpty
                              ? widget.song.source
                              : widget.song.artist,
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
                      fontSize: 10,
                      color: context.neutral(0.32),
                    ),
                  ),
                  SizedBox(
                    width: 26,
                    child: _hover
                        ? IconButton(
                            tooltip: '从队列移除',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 24,
                              height: 24,
                            ),
                            iconSize: 15,
                            onPressed: widget.onRemove,
                            icon: Icon(
                              Icons.close_rounded,
                              color: context.neutral(0.4),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(
                    width: 22,
                    child: widget.dragIndex == null
                        ? null
                        : ReorderableDragStartListener(
                            index: widget.dragIndex!,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: 17,
                                color: context.neutral(_hover ? 0.45 : 0.18),
                              ),
                            ),
                          ),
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
