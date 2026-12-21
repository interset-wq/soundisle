import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'audio_handler.dart';
import 'media_session.dart';
import 'permissions.dart';
import 'models.dart';
import 'word_lyric.dart';

part 'player_controller.types.dart';

class PlayerController extends ChangeNotifier {
  /// [engine] is injectable so tests can simulate a platform that never
  /// finishes a request; production always uses a real [AudioPlayer].
  /// [random] is injectable so shuffle behaviour can be tested deterministically.
  /// [audioHandler] is present on platforms with a media notification and
  /// receives the commands from its previous/next buttons.
  PlayerController(
    this.api, {
    AudioPlayer? engine,
    Random? random,
    this.audioHandler,
  }) : _random = random ?? Random() {
    player = engine ?? _createEngine();
    audioHandler?.attach(
      player: player,
      toggle: toggle,
      next: next,
      previous: previous,
      stop: stop,
    );
    _subscribePlayer();
    unawaited(_configureAudioSession());
    unawaited(_updateMpvAf());
    // Never open at full blast; a cold start on headphones should not hurt.
    unawaited(_applyStartupVolume());
  }

  /// Binds the state/event listeners to the active engine. Called again after
  /// a crossfade adoption swaps [player] to the preloaded instance.
  void _subscribePlayer() {
    _stateSub = player.playerStateStream.listen(_onPlayerState);
    _errorSub = player.playbackEventStream.listen(
      (_) => _ensureSessionWatch(),
      onError: _onPlayerError,
    );
  }

  void _onPlayerState(PlayerState state) {
    if (state.processingState == ProcessingState.completed) {
      _handleCompleted();
    }
    // libmpv enters idle both on an external stop (notification, Android
    // only) and spontaneously at the end of a track. Decide from the
    // current position and the watched media session instead of assuming
    // every idle is a stop, which used to clear the queue mid-playback.
    if (state.processingState == ProcessingState.idle) {
      switch (engineIdleAction(
        hasCurrent: current != null,
        sessionStarted: _sessionStarted,
        stopping: _stopping,
        handlingCompletion: _handlingCompletion,
        loading: loading,
        mediaSessionWatched: _sessionWatched,
        position: player.position,
        duration: player.duration,
      )) {
        case EngineIdleAction.complete:
          unawaited(_handleCompleted());
        case EngineIdleAction.externalStop:
          unawaited(handleExternalStop());
        case EngineIdleAction.ignore:
          break;
      }
    }
    // Only keep the periodic writer alive while audio is actually playing;
    // pause/stop save once and then let the CPU idle.
    if (state.playing) {
      _ensurePersistTimer();
    } else if (_persistTimer != null) {
      _persistTimer?.cancel();
      _persistTimer = null;
      _schedulePersist();
    }
    notifyListeners();
  }

  void _onPlayerError(Object error, StackTrace stack) {
    errorText = '$error';
    notifyListeners();
  }

  /// Pushes [defaultVolume] into the engine once. Wrapped in a catch because
  /// test doubles and headless hosts have no audio backend.
  Future<void> _applyStartupVolume() async {
    await _applyPlayerVolume();
  }

  final ApiClient api;

  /// The active engine. Swapped by the crossfade adoption path, which is why
  /// it is not final: the preloaded instance takes over at the end of the
  /// current track.
  late AudioPlayer player;
  final Random _random;

  /// Android engines get their equaliser through a [AudioPipeline]; desktop
  /// engines keep the mpv `af` chain instead.
  AndroidEqualizer? _eqEffect;
  AndroidEqualizer? _overlapEq;

  AudioPlayer _createEngine() {
    if (!Platform.isAndroid) return AudioPlayer();
    final eq = AndroidEqualizer();
    _eqEffect = eq;
    return AudioPlayer(audioPipeline: AudioPipeline(androidAudioEffects: [eq]));
  }

  final SoundisleAudioHandler? audioHandler;

  late final StreamSubscription<PlayerState> _stateSub;
  late final StreamSubscription<PlaybackEvent> _errorSub;
  StreamSubscription<void>? _noisySub;

  List<Song> queue = [];
  int index = -1;
  Song? current;
  // Kept across an explicit stop so MPRIS Play/media keys can wake the player
  // from the Stopped state by replaying the queue that was just active.
  List<Song> _stoppedQueue = const [];
  PlayInfo? playInfo;
  bool loading = false;
  String? errorText;
  String rawLyric = '';
  List<LyricLine> lyrics = [];

  /// Word-level view of [lyrics]; indices stay aligned, and
  /// `wordLyrics[i].hasWordTiming` tells the UI it can render word-by-word
  /// highlighting for line i.
  List<WordLyricLine> wordLyrics = [];
  bool lyricsLoading = false;
  bool shuffle = false;

  static const _lyricOffsetKey = 'lyrics.offset_ms';

  /// Extra delay applied to lyric timestamps, in seconds. Positive values
  /// highlight lines earlier (lyrics appear "ahead" of the audio), negative
  /// values hold them back. Persisted across launches.
  double lyricOffset = 0;

  /// End-of-track behaviour. Not persisted; every session starts at
  /// [PlaybackRepeatMode.off] like the stock music app.
  PlaybackRepeatMode repeatMode = PlaybackRepeatMode.off;

  /// 无限电台: when the queue runs out (repeat off, no sleep timer) keep
  /// playing by searching the current song's artist. Not persisted, like
  /// [repeatMode] — every session starts with it off.
  bool radioMode = false;

  /// When true, playback pauses as soon as the current track finishes. Used by
  /// the sleep timer's "after this song" option.
  bool sleepAfterCurrent = false;

  /// Notified whenever a track starts playing, so the UI can keep a
  /// "recently played" list without the controller knowing about storage.
  void Function(Song song)? onSongStarted;

  /// Playback speed, 1.0 = normal. Applied when a new track starts too.
  double speed = 1.0;

  /// When set, playback pauses automatically at that moment.
  DateTime? sleepAt;
  Timer? _sleepTimer;
  Timer? _sleepTicker;

  Duration? get sleepRemaining {
    final at = sleepAt;
    if (at == null) return null;
    final left = at.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  Future<void> setSpeed(double value) async {
    speed = value.clamp(0.5, 3.0);
    try {
      await player.setSpeed(speed);
    } catch (_) {}
    audioHandler?.refresh();
    notifyListeners();
  }

  /// Shifts lyric timestamps by [seconds] (positive = lyrics earlier) and
  /// persists the choice for the next launch.
  Future<void> setLyricOffset(double seconds) async {
    final clamped = seconds.clamp(-5.0, 5.0);
    if (clamped == lyricOffset) return;
    lyricOffset = clamped;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lyricOffsetKey, (clamped * 1000).round());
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
      notifyListeners();
      return;
    }
    sleepAt = DateTime.now().add(duration);
    // Keep the countdown label fresh in the player page.
    _sleepTicker = Timer.periodic(
      const Duration(seconds: 30),
      (_) => notifyListeners(),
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
      notifyListeners();
    });
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
  static const double defaultVolume = 0.6;

  double _volume = defaultVolume;

  /// Loudness normalisation, mirrored from the shared backend settings. The
  /// core measures each local file (EBU R128) and hands back a gain that is
  /// folded into the player volume, so it works on every platform and never
  /// touches the file itself.
  String _loudnessMode = 'track';
  double _loudnessTarget = -14;
  double _loudnessGainDb = 0;

  /// Guards against a slow measurement from an old track landing after the
  /// user already skipped to the next one.
  int _loudnessToken = 0;

  double get volume => _volume;
  Duration? get duration => player.duration;

  Duration get effectiveDuration {
    final value = player.duration;
    if (value != null && value > const Duration(seconds: 1)) return value;
    return Duration(seconds: current?.duration ?? 0);
  }

  /// Restores the last queue and track, paused at the saved position. Nothing
  /// starts playing: the stream is prepared in the background so the mini
  /// player can show the previous track right after a cold start.
  Future<void> restoreSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      lyricOffset =
          (prefs.getInt(_lyricOffsetKey) ?? 0).clamp(-5000, 5000) / 1000.0;
      final savedVolume = prefs.getDouble(_volumeKey);
      if (savedVolume != null) {
        _volume = savedVolume.clamp(0.0, 1.0);
        unawaited(_applyPlayerVolume());
        notifyListeners();
      }
      final snapshot = decodePlaybackSnapshot(prefs.getString(_snapshotKey));
      if (snapshot == null) return;
      queue = snapshot.songs;
      index = snapshot.index;
      current = snapshot.songs[snapshot.index];
      shuffle = snapshot.shuffle;
      if (shuffle) {
        // 快照里的队列就是原序；随机顺序（当前曲目在最前）重新生成即可。
        _shuffleOrder = shuffledOrder(
          queue.length,
          index < 0 ? 0 : index,
          random: _random,
        );
      }
      repeatMode = snapshot.repeat;
      speed = snapshot.speed;
      if (snapshot.position > Duration.zero) {
        _pendingResumeKey = current!.key;
        _pendingResumeAt = snapshot.position;
      }
      notifyListeners();
      unawaited(_prepareRestoredSource());
    } catch (_) {
      // Never let a bad preference entry block startup.
    }
  }

  Future<void> _prepareRestoredSource() async {
    final song = current;
    if (song == null) return;
    final generation = ++_loadGeneration;
    final resumeAt = _pendingResumeAt;
    try {
      final info = await _playInfoFor(song);
      if (generation != _loadGeneration ||
          current?.key != song.key ||
          _stopping) {
        return;
      }
      playInfo = info;
      await _loadSource(song, info);
      if (generation != _loadGeneration || current?.key != song.key) return;
      _sessionStarted = true;
      if (speed != 1.0) {
        try {
          await player.setSpeed(speed);
        } catch (_) {}
      }
      if (resumeAt != null) {
        try {
          await player.seek(resumeAt);
        } catch (_) {}
        _pendingResumeAt = null;
        _pendingResumeKey = null;
      }
      notifyListeners();
      unawaited(loadLyrics(song));
    } catch (_) {
      // Keep the restored track visible; the user can start it manually.
    }
  }

  Future<void> _loadSource(Song song, PlayInfo info) async {
    await player.setAudioSource(AudioSource.uri(Uri.parse(info.url)));
    // Android's equaliser parameters become available once the engine is
    // active; re-apply the selected preset after every source load.
    unawaited(_applyAndroidEq(_eqEffect));
    // Each track carries its own loudness measurement; re-evaluate after the
    // source is ready so the gain matches what is actually playing.
    unawaited(_refreshLoudnessGain(song));
  }

  /// Resolves a song for playback. Direct file/http tracks bypass the core,
  /// because resolving them by title would fall back to an unrelated provider
  /// version. Everything else keeps the normal provider resolution.
  Future<PlayInfo> _playInfoFor(Song song) async {
    final direct = directPlaybackUri(song);
    if (direct != null) return PlayInfo(url: direct.toString());
    return api.play(song);
  }

  /// Plays a direct URL handed over by MPRIS OpenUri. The URI may be a local
  /// file or a stream URL, so it bypasses the provider resolver and is not
  /// persisted as a restorable queue (there is no provider id to re-resolve).
  Future<void> playUri(Uri uri) async {
    final title = _uriTitle(uri);
    var song = Song(
      id: uri.toString(),
      name: title,
      artist: '',
      source: uri.scheme.isEmpty ? 'file' : uri.scheme,
      url: uri.toString(),
    );
    if (uri.scheme.toLowerCase() == 'file') {
      final inspected = await api.inspectLocalFile(uri.toFilePath());
      if (inspected != null) {
        song = Song(
          id: song.id,
          name: inspected.name.isNotEmpty ? inspected.name : song.name,
          artist: inspected.artist,
          album: inspected.album,
          duration: inspected.duration,
          size: inspected.size,
          bitrate: inspected.bitrate,
          source: song.source,
          url: song.url,
          ext: inspected.ext,
          cover: inspected.cover,
          link: inspected.link,
        );
      }
    }
    queue = [song];
    index = 0;
    current = song;
    loading = true;
    errorText = null;
    _publishMedia(song);
    notifyListeners();
    final generation = ++_loadGeneration;
    try {
      await player.setAudioSource(AudioSource.uri(uri));
      unawaited(_refreshLoudnessGain(song));
      if (generation != _loadGeneration || current?.key != song.key) return;
      _sessionStarted = true;
      unawaited(
        player.play().catchError((Object error) {
          if (generation == _loadGeneration && current?.key == song.key) {
            errorText = '$error';
            notifyListeners();
          }
        }),
      );
      _ensureSessionWatch();
      unawaited(_clearSnapshot());
    } catch (error) {
      if (generation == _loadGeneration && current?.key == song.key) {
        errorText = error is ApiException ? error.message : '$error';
      }
    } finally {
      if (generation == _loadGeneration && current?.key == song.key) {
        loading = false;
        notifyListeners();
      }
    }
  }

  static String _uriTitle(Uri uri) {
    final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
    var base = segments.isEmpty ? uri.toString() : segments.last;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    String decoded;
    try {
      decoded = Uri.decodeComponent(base).trim();
    } catch (_) {
      decoded = base.trim();
    }
    return decoded.isEmpty ? 'OpenUri' : decoded;
  }

  /// Mirrors the current track into the media notification. Called before the
  /// stream finishes loading so the notification does not keep the old title.
  void _publishMedia(Song song) {
    final handler = audioHandler;
    if (handler == null) return;
    final cover = api.coverUrl(song.cover, source: song.source);
    handler.setSong(
      id: song.key,
      title: song.displayName,
      artist: song.displayArtist,
      album: song.album,
      artUri: cover.isEmpty ? null : Uri.parse(cover),
      duration: song.duration > 0 ? Duration(seconds: song.duration) : null,
    );
  }

  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int startIndex = -1,
    bool shuffleRest = true,
  }) async {
    final oldQueue = this.queue;
    if (queue != null) {
      final source = List<Song>.from(queue);
      var start = startIndex >= 0
          ? startIndex
          : source.indexWhere((e) => e.key == song.key);
      if (start < 0) {
        source.insert(0, song);
        start = 0;
      }
      // 随机播放保持列表原序（与主流平台一致）：新列表进来时生成一份
      // 隐藏播放顺序（当前曲目在最前），队列本身不再被重排。
      if (shuffle && shuffleRest && source.length > 1) {
        _shuffleOrder = shuffledOrder(source.length, start, random: _random);
      } else if (!shuffle) {
        _shuffleOrder = null;
      }
      this.queue = source;
      index = start;
    } else if (!oldQueue.any((e) => e.key == song.key)) {
      this.queue = [song];
      index = 0;
      _shuffleOrder = null;
    } else {
      this.queue = oldQueue;
      index = oldQueue.indexWhere((e) => e.key == song.key);
    }
    current = song;
    loading = true;
    errorText = null;
    _publishMedia(song);
    onSongStarted?.call(song);
    notifyListeners();
    // Ask for the notification permission in the context of an actual play
    // action; a request at cold start is easy to miss (and some ROMs deny it).
    unawaited(AppPermissions.requestNotificationPermission());
    await _cancelCrossfade();
    final generation = ++_loadGeneration;
    try {
      final info = await _playInfoFor(song);
      // A second tap (or a restored session still loading) may have selected
      // another source while this request was in flight; never let the older
      // response replace the newer track.
      if (generation != _loadGeneration || current?.key != song.key) return;
      playInfo = info;
      await _loadSource(song, info);
      if (generation != _loadGeneration || current?.key != song.key) return;
      _sessionStarted = true;
      final resumeAt = _pendingResumeKey == song.key ? _pendingResumeAt : null;
      _pendingResumeKey = null;
      _pendingResumeAt = null;
      if (resumeAt != null) {
        try {
          await player.seek(resumeAt);
        } catch (_) {}
      }
      if (speed != 1.0) {
        await player.setSpeed(speed);
      }
      // Do not await play(): just_audio can leave that future pending when an
      // interruption races the request, while playback has already started.
      // Awaiting it used to keep [loading] true, so the mini player showed a
      // spinner instead of the pause button for the whole track.
      unawaited(
        player.play().catchError((Object error) {
          if (generation == _loadGeneration && current?.key == song.key) {
            errorText = error is ApiException ? error.message : '$error';
            notifyListeners();
          }
        }),
      );
      _ensureSessionWatch();
      _ensurePersistTimer();
      _schedulePersist();
      _armCrossfadeWatcher();
      unawaited(loadLyrics(song));
    } catch (error) {
      if (generation != _loadGeneration || current?.key != song.key) return;
      errorText = error is ApiException ? error.message : '$error';
    } finally {
      if (generation == _loadGeneration && current?.key == song.key) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Plays [replacement] in place of the current track.
  ///
  /// Used by 「切换音源」: the queue keeps its order (the shuffled order is
  /// preserved rather than re-shuffled), the position is carried over so the
  /// listener does not restart the song, and a paused player stays paused.
  Future<void> switchSource(Song replacement) async {
    final previous = current;
    if (previous != null && previous.key == replacement.key) return;
    final position = player.position;
    final wasPlaying = player.playing;
    final nextQueue = List<Song>.of(queue);
    final at = nextQueue.indexWhere((e) => e.key == current?.key);
    if (at >= 0) {
      nextQueue[at] = replacement;
    }
    _pendingResumeKey = replacement.key;
    _pendingResumeAt = position > Duration.zero ? position : null;
    await playSong(
      replacement,
      queue: nextQueue.isEmpty ? null : nextQueue,
      startIndex: at,
      shuffleRest: false,
    );
    if (!wasPlaying && playing) await pause();
  }

  Future<void> loadLyrics(Song song) async {
    lyricsLoading = true;
    rawLyric = '';
    lyrics = [];
    notifyListeners();
    try {
      final raw = await api.lyric(song);
      if (current?.key != song.key) return;
      rawLyric = raw;
      lyrics = parseLrc(raw);
      wordLyrics = parseWordLrc(raw);
    } catch (_) {
      lyrics = [];
    } finally {
      if (current?.key == song.key) {
        lyricsLoading = false;
        notifyListeners();
      }
    }
  }

  /// Replaces [song] in the queue and, when it is the current track, in the
  /// player. Local metadata edits and freshly added artwork/lyrics come back
  /// as a new [Song] with the same key, so playback does not need to restart.
  void updateSong(Song song) {
    var changed = false;
    for (var i = 0; i < queue.length; i++) {
      if (queue[i].key == song.key) {
        queue[i] = song;
        changed = true;
      }
    }
    if (current?.key == song.key) {
      current = song;
      _publishMedia(song);
      changed = true;
    }
    if (!changed) return;
    _schedulePersist();
    notifyListeners();
  }

  Future<void> toggle() async {
    if (!hasSong) return;
    if (player.playing) {
      // Fade out before pausing so the stop is not abrupt.
      await _cancelCrossfade();
      await _fadeOut();
      await player.pause();
      await _rampFade(0.0, 1.0, Duration.zero);
      _schedulePersist();
    } else {
      if (player.audioSource == null) {
        // Restored from a previous session but the stream is not ready yet
        // (or preparing it failed); load it and resume from the saved spot.
        await playSong(
          current!,
          queue: queue,
          startIndex: index,
          shuffleRest: false,
        );
        return;
      }
      if (player.processingState == ProcessingState.completed) {
        await player.seek(Duration.zero);
      }
      // Same as playSong: never let a pending play() future block the caller.
      unawaited(player.play());
      unawaited(_fadeIn());
      _schedulePersist();
    }
  }

  Future<void> pause() async {
    await _cancelCrossfade();
    await _fadeOut();
    await player.pause();
    await _rampFade(0.0, 1.0, Duration.zero);
    _schedulePersist();
  }

  bool _stopping = false;
  bool _handlingCompletion = false;
  bool _disposed = false;

  /// True once an audio source has been attached at least once. The idle state
  /// before that is normal (e.g. a restored, not-yet-played session) and must
  /// not be mistaken for a stop from the notification.
  bool _sessionStarted = false;
  bool _sessionWatched = false;

  /// Queue order from before shuffle was enabled, used to restore the list
  /// when the user turns shuffle off. Cleared on stop and cold-start restore
  /// (the saved queue is already in playback order).
  /// 随机播放的隐藏播放顺序（队列下标的排列）。与主流平台一致：[queue]
  /// 始终保持原序，[_shuffleOrder] 决定"下一首"的走向；关闭随机（置空）即
  /// 回到原序并从当前曲目继续。
  List<int>? _shuffleOrder;

  /// Position to apply after restoring a cold-start session. Kept until the
  /// stream is loaded so the snapshot stays accurate if loading fails.
  String? _pendingResumeKey;
  Duration? _pendingResumeAt;

  /// Invalidates an older load when the user picks another song while the
  /// restored source is still being prepared.
  int _loadGeneration = 0;

  Timer? _persistTimer;
  Timer? _persistDebounce;
  Timer? _volumePersist;
  static const _snapshotKey = 'player.snapshot_v1';
  static const _volumeKey = 'player.volume_v1';
  bool _watchPending = false;

  /// The foreground service is created asynchronously after playback starts,
  /// so keep retrying until the shell can attach its stop listener.
  void _ensureSessionWatch() {
    if (_sessionWatched || _watchPending) return;
    _watchPending = true;
    MediaSession.watch().then(
      (ok) {
        _watchPending = false;
        if (ok) _sessionWatched = true;
      },
      onError: (_) {
        _watchPending = false;
      },
    );
  }

  /// Ends the session and removes the ongoing media notification.
  Future<void> stop() async {
    _stopping = true;
    await _cancelCrossfade();
    try {
      try {
        await player.stop();
      } catch (_) {}
      // audio_service cannot destroy its bound foreground service, so the
      // media card would linger; the shell removes it explicitly.
      await MediaSession.stop();
      _resetSession();
    } finally {
      _stopping = false;
    }
  }

  /// Handles a stop triggered from the notification, which never reaches the
  /// Dart isolate on its own.
  Future<void> handleExternalStop() async {
    if (_stopping) return;
    _stopping = true;
    try {
      try {
        await player.stop();
      } catch (_) {}
      await MediaSession.stop();
      _resetSession();
    } finally {
      _stopping = false;
    }
  }

  void _resetSession() {
    _sessionWatched = false;
    _sessionStarted = false;
    _loadGeneration++;
    _pendingResumeKey = null;
    _pendingResumeAt = null;
    _persistTimer?.cancel();
    _persistTimer = null;
    _persistDebounce?.cancel();
    _persistDebounce = null;
    if (queue.isNotEmpty) {
      _stoppedQueue = List<Song>.of(queue);
    }
    current = null;
    playInfo = null;
    loading = false;
    errorText = null;
    rawLyric = '';
    lyrics = [];
    wordLyrics = [];
    queue = [];
    index = -1;
    _shuffleOrder = null;
    audioHandler?.clear();
    unawaited(_clearSnapshot());
    notifyListeners();
  }

  Future<void> seek(Duration position) async {
    await player.seek(position);
    _schedulePersist();
  }

  Future<void> setVolume(double volume) async {
    final next = volume.clamp(0.0, 1.0);
    if ((next - _volume).abs() < 0.001) return;
    _volume = next;
    notifyListeners();
    _scheduleVolumePersist();
    await _applyPlayerVolume();
  }

  /// Remembers the level across launches, so a new session does not jump back
  /// to [defaultVolume]. Muting is not persisted: the old audible level stays
  /// on disk and comes back on the next start.
  void _scheduleVolumePersist() {
    if (_volume <= 0.001) return;
    _volumePersist?.cancel();
    _volumePersist = Timer(const Duration(milliseconds: 500), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setDouble(_volumeKey, _volume);
      } catch (_) {}
    });
  }

  /// Applies the shared loudness-normalisation preference. Only local files can
  /// be measured, so streams keep the user's volume untouched.
  Future<void> applyLoudness(String mode, double targetLufs) async {
    final changed = mode != _loudnessMode || targetLufs != _loudnessTarget;
    _loudnessMode = mode;
    _loudnessTarget = targetLufs;
    if (!changed) return;
    await _updateMpvAf();
    await _refreshLoudnessGain(current);
  }

  /// True unified loudness on desktop (mpv backend): the engine-side
  /// loudnorm filter boosts quiet tracks and tames peaks so every track lands
  /// on the target, replacing the attenuate-only volume folding. Mobile
  /// engines have no mpv and keep the attenuate-only path.
  bool _loudnormActive = false;

  /// Rebuilds the mpv `af` chain from the loudness and equaliser preferences.
  /// Both filters live on one chain, so every change re-sends the whole thing.
  Future<void> _updateMpvAf() async {
    final parts = <String>[];
    if (_loudnessMode != 'off') {
      parts.add(
        'loudnorm=I=${_loudnessTarget.toStringAsFixed(0)}:TP=-1.5:LRA=11',
      );
    }
    final eq = _eqPreset;
    final eqAf = eq == eqOff
        ? null
        : eqPresetToMpvAf(eq, customGains: _eqCustomGains);
    if (eqAf != null) {
      parts.add(eqAf);
    }
    _loudnormActive = parts.isNotEmpty;
    try {
      await JustAudioMediaKit.setMpvProperty('af', parts.join(','));
    } catch (_) {
      // Engine without the mpv backend (mobile); attenuate-only path stays.
    }
    unawaited(_applyAndroidEq(_eqEffect));
    if (_loudnessGainDb != 0) {
      _loudnessGainDb = 0;
      await _applyPlayerVolume();
    }
  }

  /// Equaliser preset. The chain is one peaking `equalizer` filter per band —
  /// plain syntax with nothing to quote, unlike firequalizer's gain entries.
  static const eqOff = 'off';
  static const eqCustom = 'custom';
  static const _eqPresetKey = 'player.eq_preset';
  static const _eqCustomKey = 'player.eq_custom';
  static const _eqFrequencies = [
    31,
    62,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  String _eqPreset = eqOff;
  String get eqPreset => _eqPreset;

  /// Short labels for the ten custom-EQ sliders, low → high.
  static const eqFrequencyLabels = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];

  /// Per-band gains of the custom preset (dB, low → high). Edited by the
  /// sliders when the user picks the custom mode.
  List<double> _eqCustomGains = List.filled(_eqFrequencies.length, 0.0);
  List<double> get eqCustomGains => List.unmodifiable(_eqCustomGains);

  /// Named band-gain tables (dB per band, low → high). Values follow the
  /// classic player presets; subtle on purpose, boosts stay within ±4 dB so
  /// clipping stays away without a pre-amp.
  static const eqPresets = <String, List<double>>{
    'pop': [-1, 0, 1, 2, 2, 1, 0, -1, -1, -1],
    'rock': [3, 2, 0, -1, -1, 0, 2, 3, 3, 2],
    'classical': [2, 1, 0, 0, 0, 0, -1, -1, 1, 2],
    'jazz': [2, 1, 1, 0, 0, 0, 1, 1, 2, 1],
    'bass': [4, 3, 2, 1, 0, 0, 0, 0, 0, 0],
    'vocal': [-1, -1, 0, 1, 2, 2, 1, 0, -1, -1],
  };

  /// Builds the mpv `af` fragment for [preset] with the given custom gains, or
  /// null when off/unknown/no custom gains.
  @visibleForTesting
  static String? eqPresetToMpvAf(String preset, {List<double>? customGains}) {
    final gains = preset == eqCustom ? customGains : eqPresets[preset];
    if (gains == null || gains.length != _eqFrequencies.length) return null;
    final filters = <String>[];
    for (var i = 0; i < gains.length; i++) {
      final gain = gains[i];
      if (gain == 0) continue;
      final freq = _eqFrequencies[i];
      filters.add('equalizer=f=$freq:w=0.7:g=${gain.toStringAsFixed(1)}');
    }
    return filters.isEmpty ? null : filters.join(',');
  }

  /// Pushes the current preset/custom gains into just_audio's Android
  /// equaliser. Android devices expose a device-specific number of bands, so
  /// the ten preset gains are interpolated by centre frequency.
  Future<void> _applyAndroidEq(AndroidEqualizer? eq) async {
    if (eq == null) return;
    try {
      final active = _eqPreset != eqOff;
      await eq.setEnabled(active);
      if (!active) return;
      final gains = _eqPreset == eqCustom
          ? _eqCustomGains
          : eqPresets[_eqPreset];
      if (gains == null || gains.length != _eqFrequencies.length) return;
      final params = await eq.parameters;
      for (final band in params.bands) {
        final gain = _androidBandGain(band.centerFrequency, gains);
        await band.setGain(
          gain.clamp(params.minDecibels, params.maxDecibels).toDouble(),
        );
      }
    } catch (_) {
      // Equaliser support depends on the device audio HAL; playback continues.
    }
  }

  static double _androidBandGain(double centerHz, List<double> gains) {
    if (centerHz <= _eqFrequencies.first) return gains.first;
    if (centerHz >= _eqFrequencies.last) return gains.last;
    for (var i = 1; i < _eqFrequencies.length; i++) {
      final hi = _eqFrequencies[i];
      if (centerHz <= hi) {
        final lo = _eqFrequencies[i - 1];
        final t = (centerHz - lo) / (hi - lo);
        return gains[i - 1] + (gains[i] - gains[i - 1]) * t;
      }
    }
    return gains.last;
  }

  /// Applies an equaliser preset and remembers it. Persists even when the
  /// engine has no mpv (mobile), so the choice survives a platform switch.
  Future<void> setEqPreset(String preset) async {
    if (preset != eqOff &&
        preset != eqCustom &&
        !eqPresets.containsKey(preset)) {
      return;
    }
    if (preset == _eqPreset) return;
    _eqPreset = preset;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_eqPresetKey, preset);
    } catch (_) {}
    await _updateMpvAf();
  }

  /// Applies custom 10-band gains and switches the preset to custom. Values
  /// are clamped to ±12 dB so the slider range matches the mpv chain.
  Future<void> setEqCustomGains(List<double> gains) async {
    if (gains.length != _eqFrequencies.length) return;
    final clamped = [for (final g in gains) g.clamp(-12.0, 12.0).toDouble()];
    _eqCustomGains = clamped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_eqCustomKey, [
        for (final g in clamped) g.toStringAsFixed(2),
      ]);
    } catch (_) {}
    if (_eqPreset != eqCustom) {
      _eqPreset = eqCustom;
      notifyListeners();
    }
    await _updateMpvAf();
  }

  /// Restores the persisted equaliser choice at boot, before the first track
  /// loads, so the first song already plays through the chain.
  Future<void> restoreEq() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final preset = prefs.getString(_eqPresetKey);
      if (preset != null &&
          (preset == eqOff ||
              eqPresets.containsKey(preset) ||
              preset == eqCustom)) {
        _eqPreset = preset;
      }
      final custom = prefs.getStringList(_eqCustomKey);
      if (custom != null && custom.length == _eqFrequencies.length) {
        _eqCustomGains = [
          for (final raw in custom)
            (double.tryParse(raw) ?? 0).clamp(-12.0, 12.0),
        ];
      }
      await _updateMpvAf();
      notifyListeners();
    } catch (_) {}
  }

  /// Fetches the measured gain for [song] and folds it into the volume. The
  /// core caches measurements, so repeat plays are instant.
  Future<void> _refreshLoudnessGain(Song? song) async {
    final token = ++_loudnessToken;
    var gain = 0.0;
    final path = song == null ? null : _localAudioPath(song);
    if (path != null && _loudnessMode != 'off' && !_loudnormActive) {
      try {
        gain = await api.loudnessGain(path, _loudnessMode);
      } catch (_) {
        gain = 0;
      }
    }
    if (_disposed || token != _loudnessToken) return;
    if (gain == _loudnessGainDb) return;
    _loudnessGainDb = gain;
    await _applyPlayerVolume();
    notifyListeners();
  }

  /// Local file behind [song], or null for provider streams.
  static String? _localAudioPath(Song song) {
    final link = song.link.trim();
    if (link.isNotEmpty && !link.contains('://')) return link;
    final uri = Uri.tryParse(song.url.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'file') return null;
    try {
      return uri.toFilePath();
    } catch (_) {
      return null;
    }
  }

  /// Maps the slider value to the engine value, applying the normalisation
  /// gain and any active volume fade. The slider keeps showing what the user
  /// picked.
  Future<void> _applyPlayerVolume() async {
    final effective = effectiveVolume(_volume, _loudnessGainDb) * _fadeFactor;
    try {
      await player.setVolume(effective);
    } catch (_) {
      // No engine available; the value still drives the UI slider.
    }
  }

  /// Volume fade factor (0..1) used by the sleep timer and play/pause fades.
  double _fadeFactor = 1.0;
  Timer? _fadeTimer;

  /// Short fade for manual skips: keeps the switch smooth without feeling
  /// laggy. Longer than that reads as "broken", shorter does nothing.
  static const _skipFade = Duration(milliseconds: 300);

  /// Ramps [_fadeFactor] from [from] to [to] over [duration], then settles the
  /// factor at [to]. Cancels any running fade first.
  Future<void> _rampFade(double from, double to, Duration duration) async {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    const stepMs = 50;
    final steps = (duration.inMilliseconds / stepMs).round();
    if (steps <= 1) {
      _fadeFactor = to;
      await _applyPlayerVolume();
      return;
    }
    for (var i = 1; i <= steps; i++) {
      _fadeFactor = from + (to - from) * (i / steps);
      await _applyPlayerVolume();
      if (i < steps) {
        await Future<void>.delayed(const Duration(milliseconds: stepMs));
      }
    }
    _fadeFactor = to;
  }

  /// Fades the engine volume down to silence. No-op when already silent.
  Future<void> _fadeOut({
    Duration duration = const Duration(milliseconds: 700),
  }) async {
    if (_fadeFactor <= 0.001) return;
    final from = _fadeFactor;
    await _rampFade(from, 0.0, duration);
  }

  /// Fades the engine volume back up after a fade-out.
  Future<void> _fadeIn({
    Duration duration = const Duration(milliseconds: 500),
  }) async {
    if (_fadeFactor >= 0.999) return;
    final from = _fadeFactor;
    await _rampFade(from, 1.0, duration);
  }

  /// Crossfade window in seconds; 0 disables the overlap entirely. Persisted
  /// with the volume/eq family of client-only playback preferences.
  static const _crossfadeKey = 'player.crossfade_seconds';
  int _crossfadeSeconds = 0;
  int get crossfadeSeconds => _crossfadeSeconds;

  /// How long before the track end the gapless preload starts. Only the
  /// preload lead time — the swap itself is instant.
  static const gaplessPreloadWindow = Duration(seconds: 8);

  Future<void> setCrossfadeSeconds(int seconds) async {
    final next = seconds.clamp(0, 15);
    if (next == _crossfadeSeconds) return;
    _crossfadeSeconds = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_crossfadeKey, next);
    } catch (_) {}
  }

  /// Transition preference: `off`, `gapless` (preloaded next track starts the
  /// instant the current one ends — no overlap, no silence) or a crossfade
  /// window in seconds (3/6/9). Persisted as two keys; the seconds value is
  /// kept for crossfade and reused as the gapless preload window fallback.
  static const _gaplessKey = 'player.gapless';
  bool _gapless = false;
  bool get gapless => _gapless;

  Future<void> setTransition({
    required bool gapless,
    int? crossfadeSeconds,
  }) async {
    _gapless = gapless;
    if (crossfadeSeconds != null) {
      _crossfadeSeconds = crossfadeSeconds.clamp(0, 15);
    }
    if (gapless && _crossfadeSeconds <= 0) {
      // Keep a sane preload window for the next track when switching back to
      // crossfade later.
      _crossfadeSeconds = 6;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_gaplessKey, _gapless);
      await prefs.setInt(_crossfadeKey, _crossfadeSeconds);
    } catch (_) {}
  }

  /// Restores the persisted transition preference at boot.
  Future<void> restoreCrossfade() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _crossfadeSeconds = (prefs.getInt(_crossfadeKey) ?? 0).clamp(0, 15);
      _gapless = prefs.getBool(_gaplessKey) ?? false;
      notifyListeners();
    } catch (_) {}
  }

  AudioPlayer? _overlapPlayer;
  Timer? _crossfadeTimer;
  Timer? _crossfadeRampTimer;
  bool _crossfading = false;

  /// Arms the per-second check that fires the crossfade near the end of the
  /// current track. Cheap to run: every tick returns early unless a crossfade
  /// can actually start.
  void _armCrossfadeWatcher() {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    if (_crossfadeSeconds <= 0 && !_gapless) return;
    _crossfadeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_crossfadeTick());
    });
  }

  Future<void> _crossfadeTick() async {
    if (_crossfading || !playing || loading || _handlingCompletion) return;
    if (sleepAfterCurrent || sleepAt != null) return;
    if (!_gapless && _crossfadeSeconds <= 0) return;
    if (repeatMode == PlaybackRepeatMode.one) return;
    final nextIndex = index + 1;
    if (nextIndex >= queue.length) return;
    final duration = player.duration;
    if (duration == null || duration <= Duration.zero) return;
    final remaining = duration - player.position;
    // Gapless preloads earlier than a crossfade would: the second engine must
    // be loaded and waiting before the switch, but it stays silent.
    final window = _gapless
        ? gaplessPreloadWindow
        : Duration(seconds: _crossfadeSeconds);
    if (remaining > window) return;
    await _startCrossfade(queue[nextIndex]);
  }

  /// Starts the next track on a second engine while the current one keeps
  /// playing, then cross-fades the two volumes over the configured window.
  /// When the current engine completes, [_handleCompleted] adopts the second
  /// engine instead of loading the track again.
  Future<void> _startCrossfade(Song nextSong) async {
    if (_crossfading) return;
    _crossfading = true;
    try {
      final info = await _playInfoFor(nextSong);
      if (!_crossfading || _disposed) return;
      final overlapEq = Platform.isAndroid ? AndroidEqualizer() : null;
      final overlap = overlapEq == null
          ? AudioPlayer()
          : AudioPlayer(
              audioPipeline: AudioPipeline(androidAudioEffects: [overlapEq]),
            );
      _overlapPlayer = overlap;
      _overlapEq = overlapEq;
      await overlap.setVolume(0);
      await overlap.setAudioSource(AudioSource.uri(Uri.parse(info.url)));
      if (overlapEq != null) unawaited(_applyAndroidEq(overlapEq));
      if (speed != 1.0) await overlap.setSpeed(speed);
      if (_gapless) {
        // Gapless: the engine stays loaded but silent until the current track
        // completes, then adoption starts it — zero silence, zero overlap.
        return;
      }
      await overlap.play();

      // Cross-fade the two engines over the window. The main engine usually
      // completes during the ramp; its completion adopts the overlap.
      _crossfadeRampTimer?.cancel();
      const stepMs = 200;
      final steps = (_crossfadeSeconds * 1000 / stepMs).round();
      final target = effectiveVolume(_volume, _loudnessGainDb);
      var step = 0;
      _crossfadeRampTimer = Timer.periodic(
        const Duration(milliseconds: stepMs),
        (timer) async {
          step += 1;
          final t = (step / steps).clamp(0.0, 1.0);
          try {
            await player.setVolume(
              effectiveVolume(_volume, _loudnessGainDb) * (1 - t),
            );
            await overlap.setVolume(target * t);
          } catch (_) {
            timer.cancel();
          }
          if (step >= steps) timer.cancel();
        },
      );
    } catch (error) {
      // No overlap possible (offline next track, engine failure): the normal
      // completion path still switches tracks, just without a cross-fade.
      debugPrint('crossfade: start failed: $error');
      _crossfading = false;
      _overlapEq = null;
      _overlapPlayer?.dispose();
      _overlapPlayer = null;
    }
  }

  /// Swaps the preloaded overlap engine in as the active one and finishes the
  /// bookkeeping the regular play path would have done.
  Future<void> _adoptOverlap() async {
    final overlap = _overlapPlayer;
    final nextSong = index + 1 < queue.length ? queue[index + 1] : null;
    _crossfading = false;
    _crossfadeRampTimer?.cancel();
    _crossfadeRampTimer = null;
    _overlapPlayer = null;
    if (overlap == null || nextSong == null) {
      _overlapEq = null;
      await overlap?.dispose();
      return;
    }
    _stateSub.cancel();
    _errorSub.cancel();
    final old = player;
    player = overlap;
    _eqEffect = _overlapEq;
    _overlapEq = null;
    _subscribePlayer();
    unawaited(old.dispose());
    audioHandler?.attach(
      player: player,
      toggle: toggle,
      next: next,
      previous: previous,
      stop: stop,
    );
    index += 1;
    current = nextSong;
    loading = false;
    errorText = null;
    playInfo = null;
    _applyPlayerVolume();
    if (_gapless) {
      // The preloaded engine waited silently; start it at the boundary.
      unawaited(player.play().catchError((Object _) {}));
    }
    _publishMedia(nextSong);
    onSongStarted?.call(nextSong);
    _schedulePersist();
    _armCrossfadeWatcher();
    unawaited(loadLyrics(nextSong));
    notifyListeners();
  }

  /// Tears down any in-flight crossfade. Called whenever the user takes an
  /// action that invalidates it (new song, pause, stop, manual skip).
  Future<void> _cancelCrossfade() async {
    _crossfading = false;
    _crossfadeRampTimer?.cancel();
    _crossfadeRampTimer = null;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final overlap = _overlapPlayer;
    _overlapPlayer = null;
    _overlapEq = null;
    if (overlap != null) {
      try {
        await overlap.stop();
        await overlap.dispose();
      } catch (_) {}
      await _applyPlayerVolume();
    }
  }

  /// Called when a track reaches its natural end (not when the user taps
  /// "next"). Applies the sleep timer and repeat mode before auto-advancing.
  Future<void> _handleCompleted() async {
    if (_stopping || _handlingCompletion || queue.isEmpty) return;
    // A running crossfade already started the next track on a second engine;
    // adopt it instead of loading the track again (which would restart it).
    if (_crossfading) {
      await _adoptOverlap();
      return;
    }
    _handlingCompletion = true;
    try {
      final action = playbackEndAction(
        sleepAfterCurrent: sleepAfterCurrent,
        repeat: repeatMode,
        hasNext: _hasNextInPlayOrder,
      );
      switch (action) {
        case PlaybackEndAction.pauseAtStart:
          final sleepWasActive = sleepAfterCurrent;
          if (sleepWasActive) {
            sleepAfterCurrent = false;
            notifyListeners();
          }
          // Radio mode only takes over when the queue simply ran out; the
          // sleep timer and repeat rules already decided otherwise.
          if (!sleepWasActive && radioMode && index + 1 >= queue.length) {
            await _radioNext();
          } else {
            await player.pause();
            await player.seek(Duration.zero);
          }
        case PlaybackEndAction.replay:
          await player.seek(Duration.zero);
          unawaited(player.play());
        case PlaybackEndAction.advance:
          await next();
      }
    } finally {
      _handlingCompletion = false;
    }
  }

  /// 无限电台: the queue is exhausted, so look up the current song's artist
  /// on its own source and keep playing the first result that is not already
  /// in the queue. Falls back to pausing when nothing playable is found
  /// (local files, empty search, network error).
  Future<void> _radioNext() async {
    final song = current;
    if (song == null || song.source.isEmpty || song.source == 'local') {
      await player.pause();
      await player.seek(Duration.zero);
      return;
    }
    loading = true;
    notifyListeners();
    try {
      final query = song.displayArtist.isEmpty
          ? song.displayName
          : song.displayArtist;
      final results = await api.search(
        query: query,
        type: 'song',
        sources: [song.source],
        limit: 30,
      );
      final candidate = pickRadioCandidate(song, queue, results.songs);
      if (candidate == null) {
        await player.pause();
        await player.seek(Duration.zero);
        return;
      }
      queue = [...queue, candidate];
      index = queue.length - 1;
      await playSong(
        candidate,
        queue: queue,
        startIndex: index,
        shuffleRest: false,
      );
    } catch (_) {
      await player.pause();
      await player.seek(Duration.zero);
    } finally {
      if (loading) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> next() async {
    if (queue.isEmpty) return;
    if (index < 0) index = 0;
    // Manual "next" always wraps so the control never feels dead; automatic
    // end-of-queue handling happens in [_handleCompleted].
    index = _nextPlayIndex();
    // Pass the position explicitly: looking the song up by key would always
    // find the first copy, so duplicate entries in a queue got stuck.
    await _cancelCrossfade();
    await _fadeOut(duration: _skipFade);
    await playSong(
      queue[index],
      queue: queue,
      startIndex: index,
      shuffleRest: false,
    );
    unawaited(_fadeIn(duration: _skipFade));
  }

  /// Pauses when headphones are unplugged or a Bluetooth headset disconnects,
  /// matching the stock Android music app. just_audio handles audio focus and
  /// interruptions, but not the "becoming noisy" broadcast.
  Future<void> _configureAudioSession() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      if (_disposed) return;
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        if (player.playing) unawaited(player.pause());
      });
    } catch (_) {
      // Audio session support varies by platform; playback still works.
    }
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (player.position > const Duration(seconds: 4)) {
      await player.seek(Duration.zero);
      return;
    }
    index = _previousPlayIndex();
    // See [next]: an explicit index keeps duplicate queue entries distinct.
    await _cancelCrossfade();
    await _fadeOut(duration: _skipFade);
    await playSong(
      queue[index],
      queue: queue,
      startIndex: index,
      shuffleRest: false,
    );
    unawaited(_fadeIn(duration: _skipFade));
  }

  void playNext(Song song) {
    if (queue.isEmpty) {
      queue = [song];
      _schedulePersist();
      notifyListeners();
      return;
    }
    final at = index < 0 ? 0 : index + 1;
    queue.insert(at, song);
    _insertShuffleOrder(at, 1, index);
    _schedulePersist();
    notifyListeners();
  }

  void addToQueue(Song song) {
    queue.add(song);
    _shuffleOrder?.add(queue.length - 1);
    _schedulePersist();
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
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
    notifyListeners();
  }

  int get currentLyricIndex {
    if (lyrics.isEmpty) return -1;
    final pos = applyLyricOffset(position);
    var result = -1;
    for (var i = 0; i < lyrics.length; i++) {
      if (lyrics[i].time <= pos) {
        result = i;
      } else {
        break;
      }
    }
    return result;
  }

  /// Applies [lyricOffset] to a playback position for lyric highlighting.
  Duration applyLyricOffset(Duration position) =>
      position + Duration(milliseconds: (lyricOffset * 1000).round());

  void _ensurePersistTimer() {
    _persistTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      if (player.playing) _saveSnapshot();
    });
  }

  /// Coalesces bursts (seek + pause + queue change) into one write.
  void _schedulePersist() {
    _persistDebounce?.cancel();
    _persistDebounce = Timer(const Duration(milliseconds: 800), _saveSnapshot);
  }

  Future<void> _saveSnapshot() async {
    final song = current;
    if (song == null || queue.isEmpty) return;
    try {
      final pending = _pendingResumeKey == song.key;
      final snapshot = PlaybackSnapshot(
        songs: queue,
        index: index < 0 ? 0 : index,
        position: pending
            ? (_pendingResumeAt ?? Duration.zero)
            : player.position,
        shuffle: shuffle,
        repeat: repeatMode,
        speed: speed,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _snapshotKey,
        jsonEncode(encodePlaybackSnapshot(snapshot)),
      );
    } catch (_) {
      // Persistence is best-effort; playback must not be affected.
    }
  }

  Future<void> _clearSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_snapshotKey);
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    _persistDebounce?.cancel();
    _volumePersist?.cancel();
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _crossfadeTimer?.cancel();
    _crossfadeRampTimer?.cancel();
    _stateSub.cancel();
    _errorSub.cancel();
    _noisySub?.cancel();
    _overlapPlayer?.dispose();
    player.dispose();
    super.dispose();
  }
}

List<LyricLine> parseLrc(String raw) {
  final lines = <LyricLine>[];
  if (raw.trim().isEmpty) return lines;
  for (final line in raw.split('\n')) {
    // Only timestamps at the start of a line mark a new lyric line. Providers
    // that return word-synced LRC put a timestamp before every character; if
    // those were treated as line starts the same line would be repeated once
    // per character, which looks like the list is scrolling through copies of
    // the line. Leading timestamps (`[00:10.00][00:20.00]text`) still count,
    // because that is how a repeated chorus is written.
    final starts = <Match>[];
    var cursor = 0;
    while (true) {
      final match = lrcTagPattern.matchAsPrefix(line, cursor);
      if (match == null) break;
      starts.add(match);
      cursor = match.end;
      while (cursor < line.length &&
          (line[cursor] == ' ' || line[cursor] == '\t')) {
        cursor++;
      }
    }
    if (starts.isEmpty) continue;
    final text = cleanLyricText(line.replaceAll(lrcTagPattern, ''));
    if (text.isEmpty) continue;
    for (final match in starts) {
      final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
      final fractionRaw = match.group(3) ?? '0';
      final fraction = int.tryParse(fractionRaw) ?? 0;
      final ms = fractionRaw.length == 2
          ? fraction * 10
          : (fractionRaw.length == 1 ? fraction * 100 : fraction);
      lines.add(
        LyricLine(
          Duration(minutes: minutes, seconds: seconds, milliseconds: ms),
          text,
        ),
      );
    }
  }
  lines.sort((a, b) => a.time.compareTo(b.time));
  final deduped = <LyricLine>[];
  for (final line in lines) {
    if (deduped.isNotEmpty &&
        deduped.last.time == line.time &&
        deduped.last.text == line.text) {
      continue;
    }
    deduped.add(line);
  }
  return deduped;
}
