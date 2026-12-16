part of 'player_page.dart';

/// Bottom sheet for the play queue.
///
/// Opens scrolled to the current song, the way a queue is expected to behave
/// once it is longer than the screen.
class _QueueSheet extends StatefulWidget {
  const _QueueSheet({required this.player, required this.pageContext});

  final PlayerController player;
  final BuildContext pageContext;

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  /// Height of one queue row: a two-line ListTile. Used only to estimate the
  /// first jump; the real row is revealed precisely afterwards.
  static const double _rowExtent = 72;
  static const Duration _revealDuration = Duration(milliseconds: 240);

  final GlobalKey _currentKey = GlobalKey();
  ScrollController? _scrollController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealCurrent(animate: false);
    });
  }

  /// Brings the now-playing row into view even when it is far down the queue.
  ///
  /// The list builds lazily, so the row may not exist yet: jump to an estimated
  /// offset first, then fine-tune once the real row has been laid out.
  void _revealCurrent({required bool animate}) {
    final controller = _scrollController;
    final index = widget.player.index;
    if (controller == null || !controller.hasClients || index < 0) return;

    final position = controller.position;
    final estimated =
        (index * _rowExtent - position.viewportDimension * 0.3).clamp(
      0.0,
      position.maxScrollExtent,
    );
    final current = _currentKey.currentContext;
    if (current != null) {
      Scrollable.ensureVisible(
        current,
        alignment: 0.3,
        duration: animate ? _revealDuration : Duration.zero,
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (animate) {
      controller.animateTo(
        estimated,
        duration: _revealDuration,
        curve: Curves.easeOutCubic,
      );
    } else {
      controller.jumpTo(estimated);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = _currentKey.currentContext;
      if (current == null) return;
      Scrollable.ensureVisible(
        current,
        alignment: 0.3,
        duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    });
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
    final player = widget.player;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      minChildSize: 0.35,
      builder: (context, scrollController) {
        _scrollController = scrollController;
        return ListenableBuilder(
          listenable: player,
          builder: (context, _) {
            final total = player.queue.fold<Duration>(
              Duration.zero,
              (sum, song) => sum + Duration(seconds: song.duration),
            );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '播放队列',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              player.queue.isEmpty
                                  ? '暂无歌曲'
                                  : '${player.queue.length} 首 · ${_fmtLong(total)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: context.neutral(0.42),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: player.radioMode
                            ? '关闭无限电台（列表播完暂停）'
                            : '无限电台（列表播完自动续播相似歌曲）',
                        onPressed: player.toggleRadioMode,
                        icon: Icon(
                          Icons.radio_rounded,
                          size: 21,
                          color: player.radioMode ? AppColors.accent : null,
                        ),
                      ),
                      IconButton(
                        tooltip: '保存队列为歌单',
                        onPressed: player.queue.isEmpty
                            ? null
                            : () {
                                final songs = List<Song>.of(player.queue);
                                Navigator.pop(context);
                                showAddToCollectionSongs(
                                  widget.pageContext,
                                  songs,
                                );
                              },
                        icon: const Icon(
                          Icons.playlist_add_rounded,
                          size: 21,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await player.stop();
                          if (!context.mounted) return;
                          // Close the queue sheet and the now-empty player
                          // page in one go.
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        },
                        icon: const Icon(
                          Icons.stop_circle_outlined,
                          size: 17,
                          color: Colors.redAccent,
                        ),
                        label: const Text(
                          '停止播放',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    scrollController: scrollController,
                    itemCount: player.queue.length,
                    onReorderItem: (oldIndex, newIndex) {
                      player.moveQueueItem(oldIndex, newIndex);
                    },
                    itemBuilder: (context, index) {
                      final song = player.queue[index];
                      final active = index == player.index;
                      return Padding(
                        key: active ? _currentKey : ValueKey('queue-$index'),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Material(
                          color: active
                              ? AppColors.accent.withValues(alpha: 0.10)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            leading: SizedBox(
                              width: 26,
                              child: Center(
                                child: active
                                    ? Icon(
                                        Icons.graphic_eq_rounded,
                                        color: AppColors.accent,
                                        size: 20,
                                      )
                                    : Text(
                                        '${index + 1}',
                                        style: TextStyle(
                                          color: context.neutral(0.32),
                                          fontSize: 12,
                                        ),
                                      ),
                              ),
                            ),
                            title: Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? AppColors.accent : null,
                              ),
                            ),
                            subtitle: Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.neutral(0.45),
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: '从队列移除',
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: context.neutral(0.35),
                              ),
                              onPressed: () => player.removeFromQueue(index),
                            ),
                            onTap: () => player.playSong(
                              song,
                              queue: player.queue,
                              startIndex: index,
                              shuffleRest: false,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
