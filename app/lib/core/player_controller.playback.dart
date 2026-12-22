part of 'player_controller.dart';

extension PlayerControllerPlayback on PlayerController {
  Future<void> setSpeed(double value) async {
    speed = value.clamp(0.5, 3.0);
    try {
      await player.setSpeed(speed);
    } catch (_) {}
    audioHandler?.refresh();
    _notifyChanged();
  }

  /// Shifts lyric timestamps by [seconds] (positive = lyrics earlier) and
  /// persists the choice for the next launch.
  Future<void> setLyricOffset(double seconds) async {
    final clamped = seconds.clamp(-5.0, 5.0);
    if (clamped == lyricOffset) return;
    lyricOffset = clamped;
    _notifyChanged();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        PlayerController._lyricOffsetKey,
        (clamped * 1000).round(),
      );
    } catch (_) {}
  }

  /// Starts a sleep timer, or clears it when [duration] is null.
  void setSleepTimer(Duration? duration) {
    unawaited(_cancelCrossfade());
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    // A countdown and "stop after this song" are mutually exclusive.
    sleepAfterCurrent = false;
    if (duration == null) {
      sleepAt = null;
      _notifyChanged();
      return;
    }
    sleepAt = DateTime.now().add(duration);
    // Keep the countdown label fresh in the player page.
    _sleepTicker = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _notifyChanged(),
    );
    _sleepTimer = Timer(duration, () async {
      _sleepTimer = null;
      _sleepTicker?.cancel();
      _sleepTicker = null;
      sleepAt = null;
      try {
        // Fade out so a bedtime countdown does not end in an abrupt stop.
        if (player.playing) await _fadeOut();
        await player.pause();
        await _rampFade(0.0, 1.0, Duration.zero);
      } catch (_) {}
      _notifyChanged();
    });
    _notifyChanged();
  }

  /// The single user-facing mode derived from [shuffle] and [repeatMode].
  PlaybackMode get playMode {
    if (shuffle) return PlaybackMode.shuffle;
    return switch (repeatMode) {
      PlaybackRepeatMode.off => PlaybackMode.sequential,
      PlaybackRepeatMode.all => PlaybackMode.repeatAll,
      PlaybackRepeatMode.one => PlaybackMode.repeatOne,
    };
  }

  /// Cycles 顺序 → 列表循环 → 单曲循环 → 随机 → 顺序.
  void cyclePlayMode() {
    setPlayMode(switch (playMode) {
      PlaybackMode.sequential => PlaybackMode.repeatAll,
      PlaybackMode.repeatAll => PlaybackMode.repeatOne,
      PlaybackMode.repeatOne => PlaybackMode.shuffle,
      PlaybackMode.shuffle => PlaybackMode.sequential,
    });
  }

  /// Applies one mode and clears the others, because shuffle and repeat are
  /// different answers to the same question and must not both be highlighted.
  void setPlayMode(PlaybackMode mode) {
    if (mode == playMode) return;
    if (shuffle && mode != PlaybackMode.shuffle) {
      shuffle = false;
      _shuffleOrder = null;
    }
    if (mode == PlaybackMode.shuffle) {
      shuffle = true;
      // 主流平台的随机：队列保持原序，只生成隐藏播放顺序（当前曲目在最
      // 前，其余随机）。关闭随机时清空该顺序即可无缝回到原序。
      _shuffleOrder = shuffledOrder(
        queue.length,
        index < 0 ? 0 : index,
        random: _random,
      );
      repeatMode = PlaybackRepeatMode.all;
    } else {
      repeatMode = switch (mode) {
        PlaybackMode.sequential => PlaybackRepeatMode.off,
        PlaybackMode.repeatAll => PlaybackRepeatMode.all,
        PlaybackMode.repeatOne => PlaybackRepeatMode.one,
        PlaybackMode.shuffle => PlaybackRepeatMode.all,
      };
    }
    _schedulePersist();
    _notifyChanged();
  }

  /// Kept for callers that only need repeat; follows the same exclusive rules.
  void cycleRepeat() {
    if (shuffle) {
      setPlayMode(PlaybackMode.repeatAll);
      return;
    }
    setPlayMode(switch (repeatMode) {
      PlaybackRepeatMode.off => PlaybackMode.repeatAll,
      PlaybackRepeatMode.all => PlaybackMode.repeatOne,
      PlaybackRepeatMode.one => PlaybackMode.sequential,
    });
  }

  /// Toggles 无限电台 (radio) mode.
  void toggleRadioMode() {
    radioMode = !radioMode;
    _notifyChanged();
  }

  /// Pauses when the current track ends instead of advancing. Cancels any
  /// countdown timer so only one sleep rule is active.
  void setSleepAfterCurrent(bool value) {
    unawaited(_cancelCrossfade());
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    sleepAt = null;
    sleepAfterCurrent = value;
    _notifyChanged();
  }

  void toggleShuffle() {
    setPlayMode(shuffle ? PlaybackMode.sequential : PlaybackMode.shuffle);
  }

  /// Next queue index in the active play order: the shuffled order when
  /// shuffle is on (the queue itself keeps its original order), otherwise
  /// plain index+1. Both wrap so manual controls never feel dead.
  int _nextPlayIndex() {
    final order = _shuffleOrder;
    if (order != null && order.isNotEmpty) {
      final at = order.indexOf(index);
      if (at >= 0) {
        return at + 1 >= order.length ? order.first : order[at + 1];
      }
    }
    if (index + 1 >= queue.length) return 0;
    return index + 1;
  }

  int _previousPlayIndex() {
    final order = _shuffleOrder;
    if (order != null && order.isNotEmpty) {
      final at = order.indexOf(index);
      if (at >= 0) {
        return at == 0 ? order.last : order[at - 1];
      }
    }
    if (index <= 0) return queue.length - 1;
    return index - 1;
  }

  /// Whether the active play order still has a track after the current one.
  /// [_handleCompleted] consults this instead of peeking at index+1, because
  /// with shuffle on the play order is not the queue order.
  bool get _hasNextInPlayOrder {
    final order = _shuffleOrder;
    if (order != null && order.isNotEmpty) {
      final at = order.indexOf(index);
      return at >= 0 && at + 1 < order.length;
    }
    return index + 1 < queue.length;
  }

  /// Reflects an insertion of [count] entries at queue position [position]
  /// into the shuffle play order: existing entries shift, and the new ones
  /// slot in right after the current track so "next" picks them up first.
  void _insertShuffleOrder(int position, int count, int currentIndexAfter) {
    final order = _shuffleOrder;
    if (order == null) return;
    final shifted = [
      for (final i in order)
        if (i >= position) i + count else i,
    ];
    final currentAt = shifted.indexOf(currentIndexAfter);
    final insertAt = currentAt < 0 ? shifted.length : currentAt + 1;
    shifted.insertAll(insertAt, [for (var i = 0; i < count; i++) position + i]);
    _shuffleOrder = shifted;
  }

  /// Reflects removals of queue positions into the shuffle play order: the
  /// removed entries drop out and everything after them re-indexes.
  void _removeFromShuffleOrder(Set<int> removed) {
    final order = _shuffleOrder;
    if (order == null) return;
    _shuffleOrder = [
      for (final i in order)
        if (!removed.contains(i)) i - removed.where((r) => r < i).length,
    ];
  }

  bool get hasSong => current != null;

  /// What the user is actually hearing. When the requested platform could not
  /// serve the track and another one was used, its name/artist/cover/source
  /// replace the requested metadata so the UI never shows a different version
  /// than the audio. [current] stays untouched, so queue keys, favorites and
  /// download identity keep working on the requested song.
  Song? get audibleSong {
    final song = current;
    final info = playInfo;
    if (song == null || info == null || !info.fallback) return song;
    final name = info.fallbackName.trim();
    final artist = info.fallbackArtist.trim();
    final cover = info.fallbackCover.trim();
    final source = info.fallbackSource.trim();
    return Song(
      id: song.id,
      name: name.isEmpty ? song.name : name,
      artist: artist.isEmpty ? song.artist : artist,
      album: song.album,
      albumId: song.albumId,
      duration: song.duration,
      size: song.size,
      bitrate: song.bitrate,
      source: source.isEmpty ? song.source : source,
      url: song.url,
      ext: song.ext,
      cover: cover.isEmpty ? song.cover : cover,
      link: song.link,
      extra: song.extra,
      isVip: song.isVip,
    );
  }

  /// True when the fallback version differs from the requested one, so the UI
  /// can warn instead of pretending nothing changed.
  bool get fallbackVersionDiffers {
    final song = current;
    final info = playInfo;
    if (song == null || info == null || !info.fallback) return false;
    final name = info.fallbackName.trim();
    final artist = info.fallbackArtist.trim();
    return (name.isNotEmpty && name != song.name) ||
        (artist.isNotEmpty && artist != song.artist);
  }

  bool get playing => player.playing;
  bool get preview => playInfo?.preview ?? false;
  Duration get position => player.position;

  /// Startup volume. Opening at full blast is painful on headphones, so a
  /// fresh session starts at a comfortable level; only the user raises it.
}
