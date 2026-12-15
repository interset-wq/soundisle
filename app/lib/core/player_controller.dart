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

/// How playback behaves when a track reaches its end.
enum PlaybackRepeatMode {
  /// Stop after the last track in the queue.
  off,

  /// Wrap around to the first track.
  all,

  /// Replay the current track forever.
  one,
}

/// User-facing playback modes. They are mutually exclusive, so the player page
/// exposes them through a single button instead of separate shuffle/repeat
/// toggles that could be active at the same time.
enum PlaybackMode {
  /// Play the queue once, then stop.
  sequential,

  /// Wrap around at the end of the queue.
  repeatAll,

  /// Replay the current track.
  repeatOne,

  /// Play the queue in a random order, wrapping at the end.
  shuffle,
}

/// What to do when a track finishes on its own.
enum PlaybackEndAction {
  /// Pause and rewind to the start (queue ended, or sleep timer fired).
  pauseAtStart,

  /// Seek back to the start and keep playing the same track.
  replay,

  /// Move on to the next track (wrapping when repeat-all is on).
  advance,
}

/// Returns the direct URI for tracks handed over by MPRIS/agents. Such songs
/// already carry a playable `file://` or `http(s)://` URL, so asking the core
/// to resolve them again would search the providers and could silently play a
/// different version. Provider and local-library songs keep the normal path.
Uri? directPlaybackUri(Song song) {
  final raw = song.url.trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  return switch (uri.scheme.toLowerCase()) {
    'file' || 'http' || 'https' => uri,
    _ => null,
  };
}

/// Audio-engine volume after loudness normalisation. The slider keeps showing
/// the user's percentage; [gainDb] (always <= 0) is folded in here so the
/// engine plays at the corrected level.
double effectiveVolume(double volume, double gainDb) =>
    (volume * pow(10, gainDb / 20)).clamp(0.0, 1.0);

/// Pure decision helper for end-of-track behaviour, kept separate from the
/// audio player so it can be unit tested.
PlaybackEndAction playbackEndAction({
  required bool sleepAfterCurrent,
  required PlaybackRepeatMode repeat,
  required bool hasNext,
}) {
  if (sleepAfterCurrent) return PlaybackEndAction.pauseAtStart;
  if (repeat == PlaybackRepeatMode.one) return PlaybackEndAction.replay;
  if (!hasNext && repeat == PlaybackRepeatMode.off) {
    return PlaybackEndAction.pauseAtStart;
  }
  return PlaybackEndAction.advance;
}

/// What an engine `idle` state means. libmpv/just_audio enter idle on their
/// own at the end of a track (or after a decode error), and treating every
/// idle as "the user pressed stop" used to wipe the whole queue.
enum EngineIdleAction {
  /// Do nothing: a load/advance is already running, or the desktop engine
  /// dropped to idle for an internal reason.
  ignore,

  /// The track reached its end; run the normal completion rules.
  complete,

  /// A real stop action arrived from the media notification.
  externalStop,
}

/// Pure decision helper for engine idle states, kept separate from the audio
/// player so it can be unit tested.
EngineIdleAction engineIdleAction({
  required bool hasCurrent,
  required bool sessionStarted,
  required bool stopping,
  required bool handlingCompletion,
  required bool loading,
  required bool mediaSessionWatched,
  required Duration position,
  required Duration? duration,
}) {
  if (!hasCurrent ||
      !sessionStarted ||
      stopping ||
      handlingCompletion ||
      loading) {
    return EngineIdleAction.ignore;
  }
  if (duration != null &&
      duration > Duration.zero &&
      position > Duration.zero &&
      position >= duration - const Duration(seconds: 1)) {
    return EngineIdleAction.complete;
  }
  // Only Android's foreground service can deliver a stop action. On desktop
  // there is no notification stop button, so idle there is always engine
  // noise and must never clear the queue.
  if (!mediaSessionWatched) return EngineIdleAction.ignore;
  return EngineIdleAction.externalStop;
}

/// Puts [current] first and shuffles the rest. Used when shuffle is enabled so
/// the song the user picked keeps playing while the upcoming order becomes
/// random.
List<Song> shuffledQueue(
  List<Song> songs,
  int currentIndex, {
  Random? random,
}) {
  if (songs.length <= 1) return List<Song>.of(songs);
  final safe = currentIndex.clamp(0, songs.length - 1);
  final rest = List<Song>.of(songs)..removeAt(safe);
  rest.shuffle(random);
  return [songs[safe], ...rest];
}

/// Pure picker for radio (无限电台) mode: the first candidate that is
/// playable, not the current song and not already in the queue.
Song? pickRadioCandidate(
  Song current,
  List<Song> queue,
  List<Song> candidates,
) {
  final taken = <String>{current.key, ...queue.map((e) => e.key)};
  for (final song in candidates) {
    if (song.url.isEmpty || taken.contains(song.key)) continue;
    return song;
  }
  return null;
}

/// Serialised playback state used to restore the last session on cold start.
class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.songs,
    required this.index,
    required this.position,
    required this.shuffle,
    required this.repeat,
    required this.speed,
  });

  final List<Song> songs;
  final int index;
  final Duration position;
  final bool shuffle;
  final PlaybackRepeatMode repeat;
  final double speed;
}

/// Bump when the snapshot layout changes so old data is ignored instead of
/// being misread.
const playbackSnapshotVersion = 1;

Map<String, dynamic> encodePlaybackSnapshot(PlaybackSnapshot snapshot) => {
      'v': playbackSnapshotVersion,
      'songs': [for (final song in snapshot.songs) song.toJson()],
      'index': snapshot.index,
      'positionMs': snapshot.position.inMilliseconds,
      'shuffle': snapshot.shuffle,
      'repeat': snapshot.repeat.name,
      'speed': snapshot.speed,
    };

/// Returns null for missing, corrupt or outdated data; startup must never fail
/// because of a stale preference entry.
PlaybackSnapshot? decodePlaybackSnapshot(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    if ((decoded['v'] as num?)?.toInt() != playbackSnapshotVersion) {
      return null;
    }
    final songs = <Song>[];
    final rawSongs = decoded['songs'];
    if (rawSongs is List) {
      for (final item in rawSongs) {
        if (item is! Map) continue;
        try {
          songs.add(Song.fromJson(item.cast<String, dynamic>()));
        } catch (_) {}
      }
    }
    if (songs.isEmpty) return null;
    final index = ((decoded['index'] as num?)?.toInt() ?? 0)
        .clamp(0, songs.length - 1);
    final positionMs = (decoded['positionMs'] as num?)?.toInt() ?? 0;
    final repeatName = decoded['repeat'];
    final speed = ((decoded['speed'] as num?)?.toDouble() ?? 1.0)
        .clamp(0.5, 3.0);
    return PlaybackSnapshot(
      songs: songs,
      index: index,
      position: Duration(milliseconds: positionMs < 0 ? 0 : positionMs),
      shuffle: decoded['shuffle'] == true,
      repeat: PlaybackRepeatMode.values.firstWhere(
        (mode) => mode.name == repeatName,
        orElse: () => PlaybackRepeatMode.off,
      ),
      speed: speed,
    );
  } catch (_) {
    return null;
  }
}

class LyricLine {
  const LyricLine(this.time, this.text);

  final Duration time;
  final String text;
}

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
  })  : player = engine ?? AudioPlayer(),
        _random = random ?? Random() {
    audioHandler?.attach(
      player: player,
      toggle: toggle,
      next: next,
      previous: previous,
      stop: stop,
    );
    _stateSub = player.playerStateStream.listen((state) {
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
    });
    _errorSub = player.playbackEventStream.listen(
      (_) => _ensureSessionWatch(),
      onError: (Object error, StackTrace stack) {
        errorText = '$error';
        notifyListeners();
      },
    );
    _positionSub = player.positionStream.listen(_enforceAbRepeat);
    unawaited(_configureAudioSession());
    unawaited(_updateMpvLoudnorm());
    // Never open at full blast; a cold start on headphones should not hurt.
    unawaited(_applyStartupVolume());
  }

  /// Pushes [defaultVolume] into the engine once. Wrapped in a catch because
  /// test doubles and headless hosts have no audio backend.
  Future<void> _applyStartupVolume() async {
    await _applyPlayerVolume();
  }

  final ApiClient api;
  final AudioPlayer player;
  final Random _random;
  final SoundisleAudioHandler? audioHandler;

  late final StreamSubscription<PlayerState> _stateSub;
  late final StreamSubscription<PlaybackEvent> _errorSub;
  StreamSubscription<void>? _noisySub;
  StreamSubscription<Duration>? _positionSub;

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

  /// A-B repeat: loop inside [abStart]..[abEnd]. Both null means off; only
  /// [abStart] set means the user has marked A and still needs to mark B.
  /// Enforced from the position stream rather than the engine, so it also works
  /// on engines that expose no loop API.
  Duration? abStart;
  Duration? abEnd;

  /// Song the marks belong to. Switching tracks clears them: an A-B window is a
  /// property of one recording (a solo, a riff), not of the queue.
  String? _abSongKey;
  bool _abSeeking = false;

  bool get abActive => abStart != null && abEnd != null;

  /// Marks A at the current position. Marking A after B drops the stale B so
  /// the next B is guaranteed to be later than A.
  void markAbStart() {
    final at = position;
    abStart = at;
    _abSongKey = current?.key;
    if (abEnd != null && abEnd! <= at) abEnd = null;
    notifyListeners();
  }

  /// Marks B at the current position; ignored unless A exists and is earlier.
  void markAbEnd() {
    final a = abStart;
    if (a == null) return;
    final at = position;
    if (at <= a) return;
    abEnd = at;
    notifyListeners();
  }

  void clearAbRepeat() {
    if (abStart == null && abEnd == null) return;
    abStart = null;
    abEnd = null;
    _abSongKey = null;
    notifyListeners();
  }

  /// Seeks back to A once B is reached. Guarded so the seek it triggers cannot
  /// re-enter while the previous one is still in flight.
  void _enforceAbRepeat(Duration at) {
    final a = abStart;
    final b = abEnd;
    if (a == null || b == null) {
      // A track change invalidates the window even if B was never marked.
      if (abStart != null && _abSongKey != null && _abSongKey != current?.key) {
        clearAbRepeat();
      }
      return;
    }
    if (_abSongKey != current?.key) {
      clearAbRepeat();
      return;
    }
    if (_abSeeking || at < b) return;
    _abSeeking = true;
    unawaited(
      player.seek(a).whenComplete(() => _abSeeking = false),
    );
  }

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
    _sleepTicker = Timer.periodic(const Duration(seconds: 30), (_) => notifyListeners());
    _sleepTimer = Timer(duration, () async {
      _sleepTimer = null;
      _sleepTicker?.cancel();
      _sleepTicker = null;
      sleepAt = null;
      try {
        await player.pause();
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
    setPlayMode(
      switch (playMode) {
        PlaybackMode.sequential => PlaybackMode.repeatAll,
        PlaybackMode.repeatAll => PlaybackMode.repeatOne,
        PlaybackMode.repeatOne => PlaybackMode.shuffle,
        PlaybackMode.shuffle => PlaybackMode.sequential,
      },
    );
  }

  /// Applies one mode and clears the others, because shuffle and repeat are
  /// different answers to the same question and must not both be highlighted.
  void setPlayMode(PlaybackMode mode) {
    if (mode == playMode) return;
    if (shuffle && mode != PlaybackMode.shuffle) {
      shuffle = false;
      _restoreQueueOrder();
    }
    if (mode == PlaybackMode.shuffle) {
      shuffle = true;
      if (queue.length > 1) {
        // Remember the pre-shuffle order so leaving shuffle can restore it.
        _originalQueue = List<Song>.of(queue);
        queue = shuffledQueue(queue, index < 0 ? 0 : index, random: _random);
        index = 0;
      }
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
    setPlayMode(
      switch (repeatMode) {
        PlaybackRepeatMode.off => PlaybackMode.repeatAll,
        PlaybackRepeatMode.all => PlaybackMode.repeatOne,
        PlaybackRepeatMode.one => PlaybackMode.sequential,
      },
    );
  }

  /// Toggles 无限电台 (radio) mode.
  void toggleRadioMode() {
    radioMode = !radioMode;
    notifyListeners();
  }

  /// Pauses when the current track ends instead of advancing. Cancels any
  /// countdown timer so only one sleep rule is active.
  void setSleepAfterCurrent(bool value) {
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

  /// Puts the queue back into its pre-shuffle order, keeping the current song
  /// as the playing item. Songs added while shuffle was on stay at the end.
  void _restoreQueueOrder() {
    final original = _originalQueue;
    _originalQueue = null;
    if (original == null || original.isEmpty) return;
    final currentSong = current;
    final remaining = List<Song>.of(queue);
    final restored = <Song>[];
    for (final song in original) {
      final at = remaining.indexOf(song);
      if (at >= 0) restored.add(remaining.removeAt(at));
    }
    restored.addAll(remaining);
    queue = restored;
    if (currentSong != null) {
      final at = queue.indexWhere((e) => e.key == currentSong.key);
      if (at >= 0) index = at;
    }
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
      _originalQueue = null;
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
      unawaited(player.play().catchError((Object error) {
        if (generation == _loadGeneration && current?.key == song.key) {
          errorText = '$error';
          notifyListeners();
        }
      }));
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
      title: song.name,
      artist: song.artist,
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
      // Starting a new list while shuffle is on used to keep the provider's
      // order, so "next" played the list top-to-bottom despite the highlighted
      // shuffle icon. Keep the chosen track first and randomise the rest.
      if (shuffle && shuffleRest) {
        _originalQueue = List<Song>.of(source);
      } else if (!shuffle) {
        _originalQueue = null;
      }
      if (shuffle && shuffleRest && source.length > 1) {
        this.queue = shuffledQueue(source, start, random: _random);
        index = 0;
      } else {
        this.queue = source;
        index = start;
      }
    } else if (!oldQueue.any((e) => e.key == song.key)) {
      this.queue = [song];
      index = 0;
      _originalQueue = null;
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
      final resumeAt =
          _pendingResumeKey == song.key ? _pendingResumeAt : null;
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
      unawaited(player.play().catchError((Object error) {
        if (generation == _loadGeneration && current?.key == song.key) {
          errorText = error is ApiException ? error.message : '$error';
          notifyListeners();
        }
      }));
      _ensureSessionWatch();
      _ensurePersistTimer();
      _schedulePersist();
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
    final original = _originalQueue;
    if (original != null) {
      for (var i = 0; i < original.length; i++) {
        if (original[i].key == song.key) original[i] = song;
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
      await player.pause();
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
      _schedulePersist();
    }
  }

  Future<void> pause() async {
    await player.pause();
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
  List<Song>? _originalQueue;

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
    MediaSession.watch().then((ok) {
      _watchPending = false;
      if (ok) _sessionWatched = true;
    }, onError: (_) {
      _watchPending = false;
    });
  }

  /// Ends the session and removes the ongoing media notification.
  Future<void> stop() async {
    _stopping = true;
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
    _originalQueue = null;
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
    await _updateMpvLoudnorm();
    await _refreshLoudnessGain(current);
  }

  /// True unified loudness on desktop (mpv backend): the engine-side
  /// loudnorm filter boosts quiet tracks and tames peaks so every track lands
  /// on the target, replacing the attenuate-only volume folding. Mobile
  /// engines have no mpv and keep the attenuate-only path.
  bool _loudnormActive = false;

  Future<void> _updateMpvLoudnorm() async {
    String? af;
    if (_loudnessMode != 'off') {
      af = 'loudnorm=I=${_loudnessTarget.toStringAsFixed(0)}:TP=-1.5:LRA=11';
    }
    _loudnormActive = false;
    try {
      await JustAudioMediaKit.setMpvProperty('af', af);
      _loudnormActive = af != null;
    } catch (_) {
      // Engine without the mpv backend (mobile); attenuate-only path stays.
    }
    if (_loudnessGainDb != 0) {
      _loudnessGainDb = 0;
      await _applyPlayerVolume();
    }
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
  /// gain. The slider keeps showing what the user picked.
  Future<void> _applyPlayerVolume() async {
    final effective = effectiveVolume(_volume, _loudnessGainDb);
    try {
      await player.setVolume(effective);
    } catch (_) {
      // No engine available; the value still drives the UI slider.
    }
  }

  /// Called when a track reaches its natural end (not when the user taps
  /// "next"). Applies the sleep timer and repeat mode before auto-advancing.
  Future<void> _handleCompleted() async {
    if (_stopping || _handlingCompletion || queue.isEmpty) return;
    _handlingCompletion = true;
    try {
      final action = playbackEndAction(
        sleepAfterCurrent: sleepAfterCurrent,
        repeat: repeatMode,
        hasNext: index + 1 < queue.length,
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
      final query = song.artist.isEmpty ? song.name : song.artist;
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
    if (index + 1 >= queue.length) {
      // Manual "next" always wraps so the control never feels dead; automatic
      // end-of-queue handling happens in [_handleCompleted].
      index = 0;
    } else {
      index += 1;
    }
    // Pass the position explicitly: looking the song up by key would always
    // find the first copy, so duplicate entries in a queue got stuck.
    await playSong(
      queue[index],
      queue: queue,
      startIndex: index,
      shuffleRest: false,
    );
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
    index = index <= 0 ? queue.length - 1 : index - 1;
    // See [next]: an explicit index keeps duplicate queue entries distinct.
    await playSong(
      queue[index],
      queue: queue,
      startIndex: index,
      shuffleRest: false,
    );
  }

  void playNext(Song song) {
    if (queue.isEmpty) {
      queue = [song];
      _schedulePersist();
      notifyListeners();
      return;
    }
    queue.insert(index < 0 ? 0 : index + 1, song);
    _schedulePersist();
    notifyListeners();
  }

  void addToQueue(Song song) {
    queue.add(song);
    _schedulePersist();
    notifyListeners();
  }

  /// Replaces the whole queue and starts at [startIndex]. Used by the agent
  /// queue API and MPRIS OpenUri, where the queue may arrive while nothing is
  /// playing. An empty list clears the player.
  Future<void> replaceQueue(List<Song> songs, {int startIndex = 0}) async {
    final valid = songs.where((song) => song.id.isNotEmpty).toList(growable: false);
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
  }

  /// Appends songs to the end of the queue without changing playback.
  void appendToQueue(Iterable<Song> songs) {
    final valid = songs.where((song) => song.id.isNotEmpty).toList(growable: false);
    if (valid.isEmpty) return;
    queue.addAll(valid);
    _schedulePersist();
    notifyListeners();
  }

  /// Inserts songs right after the current track (or at [at] when given).
  void insertAfterCurrent(Iterable<Song> songs, {int? at}) {
    final valid = songs.where((song) => song.id.isNotEmpty).toList(growable: false);
    if (valid.isEmpty) return;
    final position = (at ?? (index < 0 ? 0 : index + 1)).clamp(0, queue.length);
    queue.insertAll(position, valid);
    if (index >= position) index += valid.length;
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
    final targets = positions
        .where((at) => at >= 0 && at < queue.length)
        .toSet()
        .toList()
      ..sort();
    if (targets.isEmpty) return;
    final removingCurrent = targets.contains(index);
    final removedBefore = targets.where((at) => at < index).length;
    final keep = List<Song>.of(queue);
    for (final at in targets.reversed) {
      keep.removeAt(at);
    }
    queue = keep;
    if (queue.isEmpty) {
      if (removingCurrent) {
        unawaited(stop());
        return;
      }
      index = -1;
    } else if (removingCurrent) {
      index = (index - removedBefore).clamp(0, queue.length - 1);
      unawaited(
        playSong(queue[index], queue: queue, startIndex: index, shuffleRest: false),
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

    List<Song> merge(Iterable<Song> songs) =>
        [for (final song in songs) updated(song) ?? song];

    final nextQueue = merge(queue);
    final nextCurrent = current == null ? null : updated(current!);
    final nextStopped = _stoppedQueue.isEmpty ? null : merge(_stoppedQueue);
    final nextOriginal = _originalQueue == null ? null : merge(_originalQueue!);
    if (!changed) return;
    queue = nextQueue;
    if (nextCurrent != null) current = nextCurrent;
    if (nextStopped != null) _stoppedQueue = nextStopped;
    if (nextOriginal != null) _originalQueue = nextOriginal;
    _schedulePersist();
    notifyListeners();
  }

  void removeFromQueue(int at) {
    if (at < 0 || at >= queue.length) return;
    final removingCurrent = at == index;
    queue.removeAt(at);
    if (at < index) index -= 1;
    if (queue.isEmpty) {
      if (removingCurrent) {
        unawaited(stop());
        return;
      }
      index = -1;
    } else if (removingCurrent) {
      index = index.clamp(0, queue.length - 1);
      unawaited(playSong(
        queue[index],
        queue: queue,
        startIndex: index,
        shuffleRest: false,
      ));
    }
    _schedulePersist();
    notifyListeners();
  }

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
        position: pending ? (_pendingResumeAt ?? Duration.zero) : player.position,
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
    _stateSub.cancel();
    _errorSub.cancel();
    _noisySub?.cancel();
    _positionSub?.cancel();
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
