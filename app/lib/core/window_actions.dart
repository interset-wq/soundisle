import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Desktop window controls implemented by the native runners.
///
/// Windows (`flutter_window.cpp`) and Linux (`my_application.cc`) register a
/// `soundisle/window` channel. Other platforms report "unsupported" so callers
/// can keep a normal button state instead of throwing.
bool get supportsFullscreen => Platform.isWindows || Platform.isLinux;

/// Last known fullscreen state, kept in sync with the native window so Esc can
/// decide synchronously whether to leave fullscreen or navigate back.
final ValueNotifier<bool> fullscreenState = ValueNotifier<bool>(false);

const MethodChannel _windowChannel = MethodChannel('soundisle/window');

Future<bool> isFullscreen() async {
  if (!supportsFullscreen) return false;
  try {
    final value =
        await _windowChannel.invokeMethod<bool>('isFullscreen') ?? false;
    fullscreenState.value = value;
    return value;
  } on MissingPluginException {
    return fullscreenState.value;
  } on PlatformException {
    return fullscreenState.value;
  }
}

/// Enters or leaves real fullscreen (no title bar, no taskbar).
/// Returns the resulting state, or `null` when the platform cannot do it.
Future<bool?> setFullscreen(bool value) async {
  if (!supportsFullscreen) return null;
  try {
    final state = await _windowChannel.invokeMethod<bool>(
      'setFullscreen',
      value,
    );
    if (state != null) fullscreenState.value = state;
    return state;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// Toggles fullscreen and returns the new state.
Future<bool?> toggleFullscreen() async {
  if (!supportsFullscreen) return null;
  try {
    final state = await _windowChannel.invokeMethod<bool>('toggleFullscreen');
    if (state != null) fullscreenState.value = state;
    return state;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
