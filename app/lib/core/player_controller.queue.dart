part of 'player_controller.dart';

extension PlayerControllerQueue on PlayerController {
  void playNext(Song song) {
    if (queue.isEmpty) {
      queue = [song];
      _schedulePersist();
      _notifyChanged();
      return;
    }
    final at = index < 0 ? 0 : index + 1;
    queue.insert(at, song);
    _insertShuffleOrder(at, 1, index);
    _schedulePersist();
    _notifyChanged();
  }

  void addToQueue(Song song) {
    queue.add(song);
    _shuffleOrder?.add(queue.length - 1);
    _schedulePersist();
    _notifyChanged();
  }

  /// Replaces the whole queue and starts at [startIndex]. Used by the agent
  /// queue API and MPRIS OpenUri, where the queue may arrive while nothing is
  /// playing. An empty list clears the player.
  Future<void> replaceQueue(List<Song> songs, {int startIndex = 0}) async {
    final valid = songs
        .where((song) => song.id.isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) {
      await stop();
      return;
    }
    final start = startIndex.clamp(0, valid.length - 1);
    await playSong(
      valid[start],
      queue: valid,
      startIndex: start,
      shuffleRest: false,
    );
    // 整队替换是新的列表：随机开着时按新列表重新生成播放顺序。
    _shuffleOrder = shuffle && queue.length > 1
        ? shuffledOrder(queue.length, index, random: _random)
        : null;
  }

  /// Appends songs to the end of the queue without changing playback.
  void appendToQueue(Iterable<Song> songs) {
    final valid = songs
        .where((song) => song.id.isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) return;
    queue.addAll(valid);
    _shuffleOrder?.addAll([
      for (var i = 0; i < valid.length; i++) queue.length - valid.length + i,
    ]);
    _schedulePersist();
    _notifyChanged();
  }

  /// Inserts songs right after the current track (or at [at] when given).
  void insertAfterCurrent(Iterable<Song> songs, {int? at}) {
    final valid = songs
        .where((song) => song.id.isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) return;
    final position = (at ?? (index < 0 ? 0 : index + 1)).clamp(0, queue.length);
    queue.insertAll(position, valid);
    if (index >= position) index += valid.length;
    _insertShuffleOrder(position, valid.length, index);
    _schedulePersist();
    _notifyChanged();
  }

  /// Replaces one queue entry in place. Replacing the current track restarts
  /// playback with the new song; other positions stay silent.
  void replaceAt(int position, Song song) {
    if (position < 0 || position >= queue.length || song.id.isEmpty) return;
    final wasCurrent = position == index;
    queue[position] = song;
    _schedulePersist();
    if (wasCurrent) {
      unawaited(
        playSong(song, queue: queue, startIndex: position, shuffleRest: false),
      );
    }
    _notifyChanged();
  }

  /// Removes several queue positions in one pass, so removing the current
  /// track does not restart playback once per entry.
  void removeManyFromQueue(Iterable<int> positions) {
    final targets =
        positions.where((at) => at >= 0 && at < queue.length).toSet().toList()
          ..sort();
    if (targets.isEmpty) return;
    final removingCurrent = targets.contains(index);
    final removedBefore = targets.where((at) => at < index).length;
    final keep = List<Song>.of(queue);
    for (final at in targets.reversed) {
      keep.removeAt(at);
    }
    queue = keep;
    _removeFromShuffleOrder(targets.toSet());
    if (queue.isEmpty) {
      if (removingCurrent) {
        unawaited(stop());
        return;
      }
      index = -1;
    } else if (removingCurrent) {
      index = (index - removedBefore).clamp(0, queue.length - 1);
      unawaited(
        playSong(
          queue[index],
          queue: queue,
          startIndex: index,
          shuffleRest: false,
        ),
      );
    } else if (index >= 0) {
      index -= removedBefore;
    }
    _schedulePersist();
    _notifyChanged();
  }

  /// Jumps to a queue position and starts playing it.
  Future<void> jumpTo(int position) async {
    if (position < 0 || position >= queue.length) return;
    await playSong(
      queue[position],
      queue: queue,
      startIndex: position,
      shuffleRest: false,
    );
  }

  /// Wakes the player from an explicit stop. Media keys should never look
  /// dead just because the notification was dismissed: replay the queue that
  /// was active before the stop, or continue the current one if it survived.
  Future<bool> resumeStoppedQueue() async {
    if (queue.isNotEmpty) {
      await jumpTo(0);
      return true;
    }
    if (_stoppedQueue.isEmpty) return false;
    await replaceQueue(List<Song>.of(_stoppedQueue));
    return true;
  }

  /// Applies an MPRIS/agent loop setting without touching the other modes.
  void setLoopMode(String loop) {
    switch (loop.trim().toLowerCase()) {
      case 'track':
        setPlayMode(PlaybackMode.repeatOne);
      case 'playlist':
        setPlayMode(PlaybackMode.repeatAll);
      case 'none':
        setPlayMode(PlaybackMode.sequential);
    }
  }

  /// Empties the queue but keeps the current track playing on its own, so
  /// "clear queue" never stops the music by surprise.
  void clearQueue() {
    if (queue.isEmpty) return;
    final song = current;
    queue = song == null ? <Song>[] : <Song>[song];
    index = queue.isEmpty ? -1 : 0;
    _shuffleOrder = shuffle && index >= 0 ? <int>[index] : null;
    _schedulePersist();
    _notifyChanged();
  }

  /// Rewrites queued local entries with fresh metadata from the library.
  ///
  /// The queue is persisted in preferences, so after a tag fix (or a manual
  /// title edit) the restored queue and the mini player would keep showing the
  /// old name until the user cleared the queue by hand.
  void refreshQueueMetadata(List<Song> library) {
    if (queue.isEmpty || library.isEmpty) return;
    final fresh = <String, Song>{
      for (final song in library)
        if (song.source == 'local') song.key: song,
    };
    if (fresh.isEmpty) return;

    var changed = false;
    Song? updated(Song song) {
      final update = fresh[song.key];
      if (update == null) return null;
      if (update.name == song.name &&
          update.artist == song.artist &&
          update.album == song.album &&
          update.cover == song.cover) {
        return null;
      }
      changed = true;
      return update;
    }

    List<Song> merge(Iterable<Song> songs) => [
      for (final song in songs) updated(song) ?? song,
    ];

    final nextQueue = merge(queue);
    final nextCurrent = current == null ? null : updated(current!);
    final nextStopped = _stoppedQueue.isEmpty ? null : merge(_stoppedQueue);
    if (!changed) return;
    queue = nextQueue;
    if (nextCurrent != null) current = nextCurrent;
    if (nextStopped != null) _stoppedQueue = nextStopped;
    _schedulePersist();
    _notifyChanged();
  }

  void removeFromQueue(int at) => removeManyFromQueue([at]);

  /// Moves an entry inside the queue, keeping the playing index correct.
  void moveQueueItem(int from, int to) {
    if (from == to) return;
    if (from < 0 || from >= queue.length) return;
    if (to < 0 || to >= queue.length) return;
    final song = queue.removeAt(from);
    queue.insert(to, song);
    if (index == from) {
      index = to;
    } else if (from < index && to >= index) {
      index -= 1;
    } else if (from > index && to <= index) {
      index += 1;
    }
    final order = _shuffleOrder;
    if (order != null) {
      int mapped(int i) {
        if (i == from) return to;
        if (from < i && i <= to) return i - 1;
        if (to <= i && i < from) return i + 1;
        return i;
      }

      _shuffleOrder = [for (final i in order) mapped(i)];
    }
    _schedulePersist();
    _notifyChanged();
  }
}
