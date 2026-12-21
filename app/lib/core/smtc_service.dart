import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'api_client.dart';
import 'player_controller.dart';

/// Windows System Media Transport Controls: the taskbar media flyout, the
/// lock screen and global hardware media keys. Mirrors [MprisService] on
/// Linux — the audio runs in this process, so button presses drive the same
/// [PlayerController] as the in-app controls. A no-op on other platforms.
class SmtcService {
  SmtcService(this.api, this.player);

  final ApiClient api;
  final PlayerController player;

  SMTCWindows? _smtc;
  StreamSubscription<PressedButton>? _buttons;
  Timer? _timelineTimer;
  bool _started = false;
  String _lastTrackKey = '';
  bool _lastPlaying = false;

  Future<void> start() async {
    if (_started || !Platform.isWindows) return;
    _started = true;
    player.addListener(_onPlayerChanged);
    try {
      await SMTCWindows.initialize();
      final smtc = SMTCWindows(
        config: const SMTCConfig(
          playEnabled: true,
          pauseEnabled: true,
          stopEnabled: true,
          nextEnabled: true,
          prevEnabled: true,
          fastForwardEnabled: false,
          rewindEnabled: false,
        ),
      );
      _smtc = smtc;
      _buttons = smtc.buttonPressStream.listen(_onButton);
      _publishState(force: true);
      debugPrint('smtc: registered');
    } catch (error) {
      debugPrint('smtc: unavailable: $error');
      await dispose();
    }
  }

  void _onButton(PressedButton button) {
    switch (button) {
      case PressedButton.play:
        if (player.hasSong && !player.playing) player.toggle();
      case PressedButton.pause:
        if (player.hasSong && player.playing) player.toggle();
      case PressedButton.stop:
        player.stop();
      case PressedButton.next:
        if (player.hasSong) {
          player.next();
        } else {
          player.resumeStoppedQueue();
        }
      case PressedButton.previous:
        if (player.hasSong) {
          player.previous();
        } else {
          player.resumeStoppedQueue();
        }
      default:
        break;
    }
  }

  void _onPlayerChanged() {
    unawaited(_publishState());
  }

  Future<void> _publishState({bool force = false}) async {
    final smtc = _smtc;
    if (smtc == null) return;
    final song = player.current;
    final playing = player.playing && song != null;

    // Per-track metadata only changes when the track does; the timeline and
    // the play/pause state change far more often and are cheap to re-send.
    if (force || song?.key != _lastTrackKey) {
      _lastTrackKey = song?.key ?? '';
      if (song == null) {
        await smtc.clearMetadata();
      } else {
        await smtc.updateMetadata(
          MusicMetadata(
            title: song.displayName,
            artist: song.displayArtist.isEmpty ? null : song.displayArtist,
            album: song.album.isEmpty ? null : song.album,
            thumbnail: api.coverUrl(song.cover, source: song.source),
          ),
        );
      }
    }

    if (force || playing != _lastPlaying) {
      _lastPlaying = playing;
      await smtc.setPlaybackStatus(
        song == null
            ? PlaybackStatus.stopped
            : playing
            ? PlaybackStatus.playing
            : PlaybackStatus.paused,
      );
    }
    _updateTimeline();

    // The SMTC timeline is a static snapshot; Windows extrapolates the
    // position from it while playing. Refresh it once a second so a paused
    // seek or slow position drift cannot accumulate.
    if (playing) {
      _timelineTimer?.cancel();
      _timelineTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _updateTimeline(),
      );
    } else {
      _timelineTimer?.cancel();
      _timelineTimer = null;
    }
  }

  void _updateTimeline() {
    final duration = player.effectiveDuration;
    _smtc?.updateTimeline(
      PlaybackTimeline(
        startTimeMs: 0,
        endTimeMs: duration.inMilliseconds,
        positionMs: player.position.inMilliseconds,
      ),
    );
  }

  Future<void> dispose() async {
    if (!_started) return;
    _started = false;
    _buttons?.cancel();
    _buttons = null;
    _timelineTimer?.cancel();
    _timelineTimer = null;
    player.removeListener(_onPlayerChanged);
    final smtc = _smtc;
    _smtc = null;
    _lastTrackKey = '';
    _lastPlaying = false;
    await smtc?.dispose();
  }
}
