part of 'player_controller.dart';

extension PlayerControllerLoudness on PlayerController {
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

  /// Fetches the measured gain for [song] and folds it into the volume. The
  /// core caches measurements, so repeat plays are instant.
  Future<void> _refreshLoudnessGain(Song? song) async {
    final token = ++_loudnessToken;
    var gain = 0.0;
    final path = song == null ? null : _localAudioPath(song);
    if (_loudnessMode == 'queue') {
      final streamFilter = path == null;
      if (streamFilter != _queueFilterForStream) {
        _queueFilterForStream = streamFilter;
        await _updateMpvAf();
      }
      if (path != null && !_loudnormActive) {
        gain = await _queueLoudnessGain();
      }
    } else if (path != null && _loudnessMode != 'off' && !_loudnormActive) {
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
    _notifyChanged();
  }

  /// Gain shared by the current queue: the core measures the whole playlist
  /// once, so songs keep their relative dynamics instead of each jumping to an
  /// absolute target. Cached until the queue's local paths change.
  Future<double> _queueLoudnessGain() async {
    final paths = <String>[];
    for (final song in queue) {
      final path = _localAudioPath(song);
      if (path != null) paths.add(path);
    }
    final signature = Object.hashAll(paths);
    if (signature == _loudnessQueueSignature) return _loudnessQueueGain;
    final token = ++_loudnessQueueToken;
    var gain = 0.0;
    try {
      gain = await api.loudnessQueueGain(paths);
    } catch (_) {
      gain = 0;
    }
    if (_disposed || token != _loudnessQueueToken) return _loudnessQueueGain;
    _loudnessQueueSignature = signature;
    _loudnessQueueGain = gain;
    return gain;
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
}
