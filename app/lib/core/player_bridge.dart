import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';
import 'player_controller.dart';

/// Connects the desktop player to the local core so CLI and MCP clients can
/// read playback state and send transport commands (play, pause, next,
/// volume...). The core never touches audio itself: it only brokers commands,
/// which keeps playback on the platform player that already handles media
/// keys, audio focus and the queue.
class PlayerBridge {
  PlayerBridge(this.api, this.player);

  final ApiClient api;
  final PlayerController player;

  final String _clientId = _randomID();
  Timer? _heartbeat;
  Timer? _reportDebounce;
  int _cursor = 0;
  bool _running = false;
  bool _reporting = false;

  /// Phones still report state so the embedded core records listening history
  /// and statistics, but only desktop exposes long-poll transport commands to
  /// external CLI/MCP clients.
  bool get _remoteControl =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    player.addListener(_onPlayerChanged);
    await _report();
    _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_report());
    });
    if (_remoteControl) unawaited(_pollLoop());
  }

  void _onPlayerChanged() {
    if (!_running) return;
    // Track changes, play/pause and volume all notify listeners. Debounce so a
    // burst (loading -> playing -> metadata) becomes one report.
    _reportDebounce?.cancel();
    _reportDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(_report());
    });
  }

  Map<String, dynamic> _statePayload() {
    final song = player.current;
    return {
      'clientId': _clientId,
      'playing': player.playing,
      'loading': player.loading,
      'position': player.position.inMilliseconds / 1000,
      'duration': player.effectiveDuration.inMilliseconds / 1000,
      'volume': player.volume,
      'queueLength': player.queue.length,
      'index': player.index,
      'loop': _loopName(player.repeatMode),
      'shuffle': player.shuffle,
      'queue': player.queue.map((entry) => entry.toJson()).toList(growable: false),
      'song': song?.toJson(),
      // Lets core (and the CLI) wait until this report proves a queue edit has
      // been applied, instead of guessing from the queue contents.
      'lastCommandId': _cursor,
    };
  }

  static String _loopName(PlaybackRepeatMode repeat) => switch (repeat) {
        PlaybackRepeatMode.off => 'none',
        PlaybackRepeatMode.all => 'playlist',
        PlaybackRepeatMode.one => 'track',
      };

  Future<void> _report() async {
    if (!_running || _reporting) return;
    _reporting = true;
    try {
      await api.reportPlayerState(_statePayload());
    } catch (_) {
      // The core may be restarting; the next heartbeat retries.
    } finally {
      _reporting = false;
    }
  }

  Future<void> _pollLoop() async {
    while (_running) {
      try {
        final result = await api.pollPlayerCommands(since: _cursor);
        if (!_running) break;
        _cursor = result.cursor;
        for (final command in result.commands) {
          await _apply(command);
        }
        if (result.commands.isNotEmpty) {
          await _report();
        }
      } catch (_) {
        if (!_running) break;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  Future<void> _apply(Map<String, dynamic> command) async {
    final action = '${command['action'] ?? ''}';
    try {
      switch (action) {
        case 'play':
          if (player.hasSong && !player.playing) await player.toggle();
        case 'pause':
          await player.pause();
        case 'toggle':
          await player.toggle();
        case 'next':
          await player.next();
        case 'previous':
          await player.previous();
        case 'stop':
          await player.stop();
        case 'seek':
          if (!player.hasSong) return;
          final target = ((command['position'] as num?) ?? 0) * 1000;
          final total = player.effectiveDuration.inMilliseconds;
          var ms = target.round();
          if (ms < 0) ms = 0;
          if (total > 0 && ms > total) ms = total;
          await player.seek(Duration(milliseconds: ms));
        case 'volume':
          await player.setVolume(((command['volume'] as num?) ?? 0).toDouble().clamp(0.0, 1.0));
        case 'queue_replace':
          final loop = command['loop'];
          if (loop is String && loop.isNotEmpty) player.setLoopMode(loop);
          await player.replaceQueue(
            _songsFromCommand(command['songs']),
            startIndex: (command['index'] as num?)?.toInt() ?? 0,
          );
        case 'queue_append':
          player.appendToQueue(_songsFromCommand(command['songs']));
        case 'queue_insert':
          final raw = command['index'];
          player.insertAfterCurrent(
            _songsFromCommand(command['songs']),
            at: raw is num && raw >= 0 ? raw.toInt() : null,
          );
        case 'queue_set':
          final raw = command['index'];
          final songs = _songsFromCommand(command['songs']);
          if (raw is num && songs.isNotEmpty) {
            player.replaceAt(raw.toInt(), songs.first);
          }
        case 'queue_remove':
          final indices = command['indices'];
          if (indices is List && indices.isNotEmpty) {
            player.removeManyFromQueue(
              indices.whereType<num>().map((value) => value.toInt()),
            );
            break;
          }
          final index = (command['index'] as num?)?.toInt();
          if (index != null) player.removeFromQueue(index);
        case 'queue_jump':
          final index = (command['index'] as num?)?.toInt();
          if (index != null) await player.jumpTo(index);
        case 'queue_shuffle':
          final enabled = command['shuffle'];
          if (enabled is bool) {
            player.setPlayMode(
              enabled ? PlaybackMode.shuffle : PlaybackMode.repeatAll,
            );
          }
        default:
          debugPrint('player bridge: ignoring unknown action "$action"');
      }
    } catch (error) {
      debugPrint('player bridge: $action failed: $error');
    }
  }

  static List<Song> _songsFromCommand(Object? raw) {
    if (raw is! List) return const [];
    final songs = <Song>[];
    for (final entry in raw) {
      if (entry is Map) {
        final song = Song.fromJson(Map<String, dynamic>.from(entry));
        if (song.id.isNotEmpty) songs.add(song);
      }
    }
    return songs;
  }

  /// Stops polling and tells the core this window is gone. Safe to call more
  /// than once.
  void dispose() {
    if (!_running) return;
    _running = false;
    _heartbeat?.cancel();
    _heartbeat = null;
    _reportDebounce?.cancel();
    _reportDebounce = null;
    player.removeListener(_onPlayerChanged);
    unawaited(api.disconnectPlayer(_clientId).catchError((_) {}));
  }

  static String _randomID() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
