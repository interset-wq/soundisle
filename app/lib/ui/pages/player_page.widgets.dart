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

/// A-B repeat: mark a start and an end, then loop between them while
/// practising a part. Values are positions in the current track, so the sheet
/// shows them as clock labels instead of raw numbers.
void showAbRepeatSheet(
  BuildContext context,
  PlayerController player, {
  required void Function(String message) onNotice,
}) {
  final position = player.position;
  String clock(Duration value) {
    final minutes = value.inMinutes;
    final seconds = value.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                const Text(
                  'A-B 重复',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Text(
                  player.abActive
                      ? '${clock(player.abStart!)} → ${clock(player.abEnd!)}'
                      : (player.abStart != null
                            ? '已设 A ${clock(player.abStart!)}，还差 B'
                            : '播到起点标 A，再播到终点标 B'),
                  style: TextStyle(
                    fontSize: 11,
                    color: context.neutral(0.42),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.flag_rounded, size: 20),
            title: const Text('设 A 为当前进度'),
            subtitle: Text(
              clock(position),
              style: const TextStyle(fontSize: 11),
            ),
            onTap: () {
              player.markAbStart();
              Navigator.pop(sheetContext);
              onNotice('已设 A：${clock(position)}');
            },
          ),
          ListTile(
            dense: true,
            enabled: player.abStart != null && position > player.abStart!,
            leading: const Icon(Icons.sports_score_rounded, size: 20),
            title: const Text('设 B 为当前进度'),
            subtitle: Text(
              player.abStart == null
                  ? '先设置 A'
                  : (position <= player.abStart!
                        ? '当前进度还没过 A'
                        : clock(position)),
              style: const TextStyle(fontSize: 11),
            ),
            onTap: () {
              player.markAbEnd();
              Navigator.pop(sheetContext);
              if (player.abActive) onNotice('A-B 重复已开启');
            },
          ),
          ListTile(
            dense: true,
            enabled: player.abStart != null,
            leading: const Icon(Icons.close_rounded, size: 20),
            title: const Text('清除 A-B'),
            onTap: () {
              player.clearAbRepeat();
              Navigator.pop(sheetContext);
              onNotice('已清除 A-B');
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

void showSpeedSheet(BuildContext context, PlayerController player) {
  const options = [0.75, 1.0, 1.25, 1.5, 2.0];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '播放速度',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          for (final value in options)
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: Text(value == 1.0 ? '正常' : '$value x'),
              trailing: player.speed == value
                  ? Icon(
                      Icons.check_rounded,
                      size: 20,
                      color: AppColors.accent,
                    )
                  : null,
              onTap: () {
                player.setSpeed(value);
                Navigator.pop(sheetContext);
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// 定时停止播放。剩余时间的展示文案由调用方算好传入（[remainingLabel]），
/// sheet 本身是打开瞬间的静态快照，不订阅播放器。
void showSleepSheet(
  BuildContext context,
  PlayerController player, {
  required String remainingLabel,
  required void Function(String message) onNotice,
}) {
  const options = <(String, Duration?)>[
    ('关闭定时', null),
    ('15 分钟', Duration(minutes: 15)),
    ('30 分钟', Duration(minutes: 30)),
    ('60 分钟', Duration(minutes: 60)),
  ];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                const Text(
                  '定时停止播放',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                if (player.sleepAfterCurrent)
                  Text(
                    '本曲结束后暂停',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.42),
                    ),
                  )
                else if (player.sleepRemaining != null)
                  Text(
                    remainingLabel,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.42),
                    ),
                  ),
              ],
            ),
          ),
          for (final option in options)
            ListTile(
              dense: true,
              title: Text(option.$1),
              onTap: () {
                player.setSleepTimer(option.$2);
                Navigator.pop(sheetContext);
                onNotice(
                  option.$2 == null ? '已取消定时停止' : '将在 ${option.$1}后暂停播放',
                );
              },
            ),
          ListTile(
            dense: true,
            title: const Text('播完当前歌曲'),
            trailing: player.sleepAfterCurrent
                ? Icon(
                    Icons.check_rounded,
                    size: 20,
                    color: AppColors.accent,
                  )
                : null,
            onTap: () {
              final enable = !player.sleepAfterCurrent;
              player.setSleepAfterCurrent(enable);
              Navigator.pop(sheetContext);
              onNotice(
                enable ? '将在当前歌曲结束后暂停' : '已取消本曲结束后暂停',
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
