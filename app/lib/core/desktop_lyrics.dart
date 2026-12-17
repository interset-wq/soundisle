import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_controller.dart';

/// Main-window side of the desktop lyrics overlay: owns the floating window
/// and pushes the current lyric line into it whenever playback advances.
/// Windows-only; every other platform is a no-op. The overlay window itself
/// lives in `ui/desktop_lyrics_overlay.dart` and runs its own Flutter engine.
///
/// Notifies listeners when [enabled] flips, including when the overlay was
/// closed from its own close button instead of the settings toggle.
class DesktopLyricsController extends ChangeNotifier {
  DesktopLyricsController._();

  static final DesktopLyricsController instance = DesktopLyricsController._();

  static const _prefKey = 'desktop_lyrics.enabled';
  static const _windowArguments = 'desktop_lyrics';

  PlayerController? _player;
  WindowController? _overlay;
  bool _enabled = false;
  bool _listening = false;
  String _lastSent = '';

  bool get enabled => _enabled;

  /// Applies the persisted choice. Call once after the player is ready; with
  /// no stored preference the overlay stays closed (opt-in feature).
  Future<void> restore(PlayerController player) async {
    if (!Platform.isWindows) return;
    _player = player;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKey) ?? false) {
        await setEnabled(true);
      }
    } catch (error) {
      debugPrint('desktopLyrics: restore failed: $error');
    }
  }

  /// Turns the overlay on or off and remembers the choice.
  Future<void> setEnabled(bool value) async {
    if (!Platform.isWindows || _enabled == value) return;
    _enabled = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, value);
    } catch (_) {}

    if (value) {
      await _openOverlay();
    } else {
      await _closeOverlay();
    }
  }

  /// Marks the overlay as gone after the user closed it from its own close
  /// button. The settings toggle follows without a rebuild race.
  Future<void> _markClosed() async {
    if (!_enabled && _overlay == null) return;
    _enabled = false;
    _overlay = null;
    _lastSent = '';
    if (_listening) {
      _listening = false;
      _player?.removeListener(_pushLyric);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, false);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _openOverlay() async {
    final player = _player;
    if (_overlay != null || player == null) return;
    try {
      final controller = await WindowController.create(
        const WindowConfiguration(arguments: _windowArguments),
      );
      _overlay = controller;
      await controller.show();
      if (!_listening) {
        _listening = true;
        player.addListener(_pushLyric);
      }
      // The first tick may already be mid-song; push the current line once.
      _pushLyric();
    } catch (error) {
      debugPrint('desktopLyrics: open failed: $error');
      _overlay = null;
      _enabled = false;
    }
  }

  Future<void> _closeOverlay() async {
    if (_listening) {
      _listening = false;
      _player?.removeListener(_pushLyric);
    }
    final controller = _overlay;
    _overlay = null;
    _lastSent = '';
    if (controller == null) return;
    try {
      await controller.invokeMethod('close');
    } catch (_) {}
  }

  void _pushLyric() {
    final controller = _overlay;
    final player = _player;
    if (controller == null || player == null) return;
    final index = player.currentLyricIndex;
    final text = (index >= 0 && index < player.lyrics.length)
        ? player.lyrics[index].text
        : '';
    final payload = '$text|${player.current?.name ?? ''}';
    if (payload == _lastSent) return;
    _lastSent = payload;
    unawaited(
      controller
          .invokeMethod('updateLyric', {
            'text': text,
            'song': player.current?.name ?? '',
          })
          .then((_) {})
          .catchError((Object _) async {
            // The overlay engine is gone (its close button destroys the
            // window). Sync the settings state so the toggle flips off.
            await _markClosed();
          }),
    );
  }
}
