import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// Media-session bridge for the notification, lock screen and Bluetooth
/// controls.
///
/// just_audio_background can only expose previous/next when it owns the
/// playlist. This app keeps its queue in [PlayerController], so the commands
/// are routed back there instead; the notification always shows both buttons.
class SoundisleAudioHandler extends BaseAudioHandler with SeekHandler {
  AudioPlayer? _player;
  StreamSubscription<PlaybackEvent>? _eventSub;
  StreamSubscription<Duration?>? _durationSub;

  Future<void> Function()? onToggle;
  Future<void> Function()? onNext;
  Future<void> Function()? onPrevious;
  Future<void> Function()? onStop;

  /// Connects the handler to the single player owned by [PlayerController].
  void attach({
    required AudioPlayer player,
    required Future<void> Function() toggle,
    required Future<void> Function() next,
    required Future<void> Function() previous,
    required Future<void> Function() stop,
  }) {
    _player = player;
    onToggle = toggle;
    onNext = next;
    onPrevious = previous;
    onStop = stop;
    _eventSub?.cancel();
    _durationSub?.cancel();
    _eventSub = player.playbackEventStream.listen(
      (_) => _broadcast(),
      onError: (Object _, StackTrace _) {},
    );
    _durationSub = player.durationStream.listen((duration) {
      final item = mediaItem.value;
      if (item != null && duration != null && item.duration != duration) {
        mediaItem.add(item.copyWith(duration: duration));
      }
      _broadcast();
    });
  }

  /// Publishes the current track immediately, before the stream has finished
  /// loading, so the notification title and artwork do not lag behind the UI.
  void setSong({
    required String id,
    required String title,
    required String artist,
    String album = '',
    Uri? artUri,
    Duration? duration,
  }) {
    mediaItem.add(
      MediaItem(
        id: id,
        title: title,
        artist: artist.isEmpty ? null : artist,
        album: album.isEmpty ? null : album,
        artUri: artUri,
        duration: duration,
      ),
    );
    _broadcast();
  }

  /// Clears the notification after playback is stopped.
  void clear() {
    mediaItem.add(null);
    queue.add(const []);
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
        controls: const [],
      ),
    );
  }

  /// Re-broadcasts the current state after a change that does not emit a
  /// playback event by itself (for example playback speed).
  void refresh() => _broadcast();

  @override
  Future<void> play() async {
    if (_player?.playing ?? false) return;
    await onToggle?.call();
  }

  @override
  Future<void> pause() async {
    if (!(_player?.playing ?? false)) return;
    await onToggle?.call();
  }

  @override
  Future<void> skipToNext() async => onNext?.call();

  @override
  Future<void> skipToPrevious() async => onPrevious?.call();

  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  @override
  Future<void> stop() async {
    await onStop?.call();
    clear();
  }

  void _broadcast() {
    final player = _player;
    if (player == null) return;
    final processing = switch (player.processingState) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };
    final playing = player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processing,
        playing:
            playing &&
            processing != AudioProcessingState.idle &&
            processing != AudioProcessingState.completed,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
      ),
    );
  }
}
