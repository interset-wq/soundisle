part of 'player_controller.dart';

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
/// Pure helper for mainstream shuffle: the queue keeps its list order and a
/// hidden play order decides what comes next — the current track first, the
/// rest in random order. Returns queue indices into a list of [length].
List<int> shuffledOrder(int length, int currentIndex, {Random? random}) {
  if (length <= 0) return const [];
  final current = currentIndex.clamp(0, length - 1);
  final rest = [
    for (var i = 0; i < length; i++)
      if (i != current) i,
  ]..shuffle(random);
  return [current, ...rest];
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
